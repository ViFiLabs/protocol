// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {ssAMMSwapRouter} from "./ssAMMHook.t.sol";
import {HookCoreStub} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";
import {FT} from "src/tokens/FT.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @notice The handler-based counterpart to `ssAMMRounding.t.sol`'s hand-rolled bounded
/// sequences: the SAME ghost properties (share-price monotonicity, D never falling on a
/// swap, withdrawal/claim pro-rata, the reserve ledger against ERC-6909 custody), but
/// driven by Foundry's own invariant engine rather than a fixed round-robin dice roll --
/// longer sequences (`foundry.toml`'s invariant `depth`, 40/50/100 across
/// default/pr/ci), smarter call selection, and shrinking on a counterexample.
/// @dev EVERY ACTION ASSERTS ITS OWN LOCAL INVARIANT, INSIDE THE CALL, exactly as
/// `ssAMMRounding.t.sol`'s `_step*` helpers do: a before/after comparison local to the one
/// operation, so a run is robust to whatever state the PREVIOUS call left behind. The
/// `invariant_*` functions on `ssAMMInvariantTest` below re-check the stateless properties
/// (ledger == custody, supply never zero) after every call in addition, which is Foundry's
/// own default cadence for them.
/// @dev A REFUSAL IS A SKIPPED STEP, NOT A FAILURE, for the same reason
/// `ssAMMRounding.t.sol` treats one that way: an unpriceable trade or a solver that cannot
/// converge at extreme skew is the protocol refusing to mis-price (`ssAMMMath__DidNotConverge`,
/// documented at `ssAMMHook.sol:652` as the same limit Curve's own solver shares), not a
/// defect this harness should fail a run on. `foundry.toml`'s `fail_on_revert = false` is
/// the matching engine-level setting: a reverting call is simply not counted toward the
/// run, same as this file's own `try/catch` on top of it.
contract ssAMMHandler is Test {
    ssAMMHook public hook;
    PoolKey public key;
    bool public ftIsCurrency0;
    ssAMMSwapRouter public router;
    FT public ft;
    HookCoreStub public rentStub;
    address public lp;
    address public issuer;

    uint256 internal constant SSAMM_A = 100;
    uint256 internal constant FT_LEG = 1_000e18;
    uint256 internal constant FIAT_LEG = 1_000e6;

    /// @dev `_assertDNeverFalls`'s tolerance on its own independent re-solve, not on the
    /// contract: `ssAMMRounding.t.sol`'s own `D_SOLVE_NOISE_WEI` constant carries the full
    /// reasoning (`ssAMMMath.d` floors in two sequential `mulDiv` steps whose order is not
    /// commutative, confirmed by direct fuzzing: 20,000 random `(x, y, a)` triples, up to a
    /// few wei of difference either sign). This copy exists because this file's handler
    /// cannot see that one's private constant across files; the value and the reasoning are
    /// identical.
    uint256 internal constant D_SOLVE_NOISE_WEI = 2;

    /// @dev One swap in this many is a dust swap, drawn from one raw unit of the specified leg up to `DUST_MAX`, so
    /// the curve's rounding at the smallest sizes is driven as well as its rounding at pool-sized ones
    uint256 internal constant DUST_ONE_IN = 4;
    uint256 internal constant DUST_MAX = 1_000;
    /// @dev The ratio between the legs, in WAD, past which the solver may refuse to converge
    uint256 internal constant SKEW_LIMIT = 1_000;

    /// @dev RECORDED, NOT ASSERTED, AND THAT IS THE POINT. A direct `assertGe`/`assertEq`
    /// call inside an action below runs through Foundry's handler dispatch, which honours
    /// `fail_on_revert = false` (this file's own header explains why that setting is
    /// correct): a failing forge-std assertion reverts via the `vm.assertTrue` cheatcode
    /// under the hood, so the SAME setting that correctly discards an expected protocol
    /// refusal would ALSO silently discard a genuine invariant violation, and the run would
    /// report `[PASS]` having never actually checked it. `_check` below records a
    /// violation into storage instead of reverting; `ssAMMInvariantTest.
    /// invariant_handlerAssertionsHeld` (NOT a handler selector, so never discarded) is
    /// what actually fails the run on it, on the very next post-call check Foundry runs.
    bool public ghost_violated;
    string public ghost_violationMessage;

    /// @dev Swaps that landed, of them the dust ones, and swaps the pool refused with an error the design names for
    /// them. Any other revert is recorded with its selector and fails `invariant_noUnnamedSwapRefusal`
    uint256 public swapsLanded;
    uint256 public dustSwapsLanded;
    uint256 public swapsRefused;
    uint256 public unnamedSwapRefusals;
    bytes public firstUnnamedSwapRefusal;
    /// @dev The same for deposits
    uint256 public depositsLanded;
    uint256 public depositsRefused;
    uint256 public unnamedDepositRefusals;
    bytes public firstUnnamedDepositRefusal;
    /// @dev Withdrawals, terminated-currency claims and sweeps that ran to their last assertion. Their reverts are
    /// dropped by `fail_on_revert = false`, so a path that always reverts shows only as a count that stays zero
    uint256 public withdrawsLanded;
    uint256 public claimsLanded;
    uint256 public sweepsLanded;

    function _check(bool ok, string memory message) internal {
        if (!ok && !ghost_violated) {
            ghost_violated = true;
            ghost_violationMessage = message;
        }
    }

    constructor(
        ssAMMHook hook_,
        PoolKey memory key_,
        bool ftIsCurrency0_,
        ssAMMSwapRouter router_,
        FT ft_,
        HookCoreStub rentStub_,
        address lp_,
        address issuer_
    ) {
        hook = hook_;
        key = key_;
        ftIsCurrency0 = ftIsCurrency0_;
        router = router_;
        ft = ft_;
        rentStub = rentStub_;
        lp = lp_;
        issuer = issuer_;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Actions                             */
    /*.•°:°.´+˚.*°.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @notice A deposit of independently sized legs, asserted against the share price it
    /// was priced on. A skewed deposit is in domain on purpose: pro-rata on `D` is the
    /// rule, and a leg-summing ledger would mint more.
    function deposit(uint256 ftSeed, uint256 fiatSeed, uint256 actorSeed) external {
        _refuel();
        address payer = actorSeed % 2 == 0 ? lp : issuer;
        uint256 ftAmt = bound(ftSeed, 1e15, 1_000e18);
        uint256 fiatAmt = bound(fiatSeed, 1e3, 1_000e6);
        (uint256 a0, uint256 a1) = _legs(ftAmt, fiatAmt);
        (uint256 r0, uint256 r1) = hook.reserves();
        bool skewed = _skewed(r0, r1) || _skewed(r0 + a0, r1 + a1);
        try this.depositLegs(payer, a0, a1) {
            depositsLanded++;
        } catch (bytes memory reason) {
            if (_isNamedDepositRefusal(_hookError(reason), skewed)) {
                depositsRefused++;
            } else {
                if (unnamedDepositRefusals == 0) firstUnnamedDepositRefusal = _hookError(reason);
                unnamedDepositRefusals++;
            }
        }
    }

    /// @dev The body of a deposit, a call of its own so the handler can tell a refusal from a failure. Not a target
    /// selector of the campaign
    function depositLegs(address payer, uint256 a0, uint256 a1) external {
        uint256 priceBefore = _priceOf();
        _add(payer, payer, a0, a1);
        _check(_priceOf() >= priceBefore, "a deposit never lowers the share price");
        _assertLedgerTracksCustody();
    }

    /// @dev The refusals the pool makes by name for a deposit: one too small to raise D, and the solver that cannot
    /// converge on a pool whose legs stand more than `SKEW_LIMIT` apart
    function _isNamedDepositRefusal(bytes memory inner, bool skewed) internal pure returns (bool) {
        bytes4 selector = inner.length >= 4 ? bytes4(inner) : bytes4(0);
        if (selector == Errors.ssAMMMath__DidNotConverge.selector) return skewed;
        return selector == Errors.ssAMM__NoLiquidityToAdd.selector;
    }

    /// @notice A swap in either shape, sized inside the specified leg's own reserves so the
    /// curve can always price it.
    function swap(uint256 amountSeed, uint256 directionSeed, bool exactOut) external {
        _refuel();
        _ensurePool();
        bool zeroForOne = directionSeed % 2 == 0;
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 amount, bool dust) =
            _swapAmount(amountSeed, exactOut ? (zeroForOne ? r1 : r0) : (zeroForOne ? r0 : r1));

        (uint256 dBefore, bool dBeforeOk) = _dOfForSwap(zeroForOne);
        try router.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: exactOut ? int256(amount) : -int256(amount),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            })
        ) returns (
            BalanceDelta
        ) {
            swapsLanded++;
            if (dust) dustSwapsLanded++;
        } catch (bytes memory reason) {
            _recordSwapRefusal(reason, exactOut, amount, zeroForOne ? r1 : r0, _skewed(r0, r1));
            return;
        }

        _assertDNeverFalls(zeroForOne, dBefore, dBeforeOk);
        _assertLedgerTracksCustody();
    }

    /// @dev The size of a swap against the leg it specifies: a tenth of the leg at most and a thousandth at least, and
    /// one draw in `DUST_ONE_IN` a few raw units
    function _swapAmount(uint256 amountSeed, uint256 rSpecified) internal pure returns (uint256 amount, bool dust) {
        uint256 hi = rSpecified / 10;
        if (hi == 0) hi = 1;
        uint256 lo = rSpecified / 1000 + 1;
        if (lo > hi) lo = hi;
        amount = bound(amountSeed, lo, hi);
        dust = amountSeed % DUST_ONE_IN == 0;
        if (dust) amount = bound(amountSeed >> 8, 1, hi < DUST_MAX ? hi : DUST_MAX);
    }

    /// @dev Counts a refused swap as named or records its error
    function _recordSwapRefusal(bytes memory reason, bool exactOut, uint256 amount, uint256 rOut, bool skewed)
        internal
    {
        bytes memory inner = _hookError(reason);
        if (_isNamedSwapRefusal(inner, exactOut, amount, rOut, skewed)) {
            swapsRefused++;
        } else {
            if (unnamedSwapRefusals == 0) firstUnnamedSwapRefusal = inner;
            unnamedSwapRefusals++;
        }
    }

    /// @dev The refusals the pool makes by name for a swap, read from the error inside the PoolManager's wrapper: an
    /// exact-out swap that asks for the whole output reserve or more, an exact-out swap of a few raw units whose input
    /// rounds to nothing, and an output leg a swap would empty or a solver that cannot converge on a pool whose legs
    /// stand more than `SKEW_LIMIT` apart. A swap refused with any other error is recorded
    function _isNamedSwapRefusal(bytes memory inner, bool exactOut, uint256 amount, uint256 rOut, bool skewed)
        internal
        pure
        returns (bool)
    {
        bytes4 selector = inner.length >= 4 ? bytes4(inner) : bytes4(0);
        if (selector == Errors.ssAMM__InsufficientReserves.selector) return skewed || (exactOut && amount >= rOut);
        if (selector == Errors.ssAMM__SwapAmountTooSmall.selector) return exactOut && amount <= DUST_MAX;
        if (selector == Errors.ssAMMMath__DidNotConverge.selector) return skewed;
        return false;
    }

    /// @dev Whether one reserve is more than `SKEW_LIMIT` times the other, both in WAD
    function _skewed(uint256 r0, uint256 r1) internal view returns (bool) {
        (uint256 s0, uint256 s1) = _scalesOf();
        (uint256 x, uint256 y) = (r0 * s0, r1 * s1);
        return x > y * SKEW_LIMIT || y > x * SKEW_LIMIT;
    }

    /// @dev The error a hook raised, out of the PoolManager's wrapper around it
    function _hookError(bytes memory reason) internal pure returns (bytes memory inner) {
        if (reason.length < 4 || bytes4(reason) != CustomRevert.WrappedError.selector) return reason;
        bytes memory body = new bytes(reason.length - 4);
        for (uint256 i = 0; i < body.length; i++) {
            body[i] = reason[i + 4];
        }
        (,, inner,) = abi.decode(body, (address, bytes4, bytes, bytes));
    }

    /// @notice A partial exit through canon's two steps, with the two Bunni v2 forensics
    /// asserted on it: the payout is at most the pro-rata slice of each reserve, and the
    /// remaining holders' per-share claim on each reserve never fell.
    function withdraw(uint256 sharesSeed, uint256 actorSeed) external {
        _refuel();
        address owner = actorSeed % 2 == 0 ? lp : issuer;
        uint256 held = hook.shares(owner);
        if (held == 0) {
            _ensureRow(owner);
            held = hook.shares(owner);
        }
        uint256 b = bound(sharesSeed, 1, held);

        (uint256 r0Before, uint256 r1Before) = hook.reserves();
        uint256 supplyBefore = hook.totalShares() + hook.totalPending();
        (uint256 out0, uint256 out1) = _withdraw(owner, b);

        _check(out0 * supplyBefore <= r0Before * b, "leg 0 paid at most its pro-rata slice");
        _check(out1 * supplyBefore <= r1Before * b, "leg 1 paid at most its pro-rata slice");
        _assertPerShareClaimNeverFalls(r0Before, r1Before, supplyBefore);
        _assertLedgerTracksCustody();
        _check(hook.totalShares() + hook.totalPending() >= SSAMM_MINIMUM_LIQUIDITY, "the supply never returns to zero");
        withdrawsLanded++;
    }

    /// @notice The terminated-currency claim, driven directly since the hook admits it
    /// from its core alone. Same two forensics as a release.
    function claim(uint256 actorSeed) external {
        _refuel();
        address owner = actorSeed % 2 == 0 ? lp : issuer;
        uint256 b = hook.shares(owner) + hook.pendingShares(owner);
        if (b == 0) {
            _ensureRow(owner);
            b = hook.shares(owner) + hook.pendingShares(owner);
        }

        (uint256 r0Before, uint256 r1Before) = hook.reserves();
        uint256 supplyBefore = hook.totalShares() + hook.totalPending();
        (uint256 out0, uint256 out1) = abi.decode(_viaCore(abi.encodeCall(hook.claimBook, (owner))), (uint256, uint256));

        _check(out0 * supplyBefore <= r0Before * b, "leg 0 paid at most its pro-rata slice");
        _check(out1 * supplyBefore <= r1Before * b, "leg 1 paid at most its pro-rata slice");
        _assertPerShareClaimNeverFalls(r0Before, r1Before, supplyBefore);
        _assertLedgerTracksCustody();
        _check(hook.totalShares() + hook.totalPending() >= SSAMM_MINIMUM_LIQUIDITY, "the supply never returns to zero");
        claimsLanded++;
    }

    /// @notice Tokens sent straight to the hook, then the sweep. While a Guarantor share is
    /// live or pending, the sweep pays out exactly the donation and leaves the reserves and the
    /// supply alone; once only the locked row is left, it empties the pool and resets the row.
    function donateAndSweep(uint256 ftSeed, uint256 fiatSeed) external {
        _refuel();
        uint256 ftAmt = bound(ftSeed, 0, FT_LEG);
        uint256 fiatAmt = bound(fiatSeed, 0, FIAT_LEG);
        vm.startPrank(lp);
        IERC20(address(ft)).transfer(address(hook), ftAmt);
        IERC20(Addresses.CNGN).transfer(address(hook), fiatAmt);
        vm.stopPrank();
        (uint256 d0, uint256 d1) = _legs(ftAmt, fiatAmt);

        (uint256 r0Before, uint256 r1Before) = hook.reserves();
        uint256 supplyBefore = hook.totalShares() + hook.totalPending();
        bool ownedBefore = supplyBefore > SSAMM_MINIMUM_LIQUIDITY;
        (uint256 out0, uint256 out1) =
            abi.decode(_viaCore(abi.encodeCall(hook.sweep, (address(0xBEEF), address(0xBEEF)))), (uint256, uint256));

        (uint256 r0, uint256 r1) = hook.reserves();
        if (ownedBefore) {
            _check(out0 == d0 && out1 == d1, "a sweep over live shares pays out exactly the donation");
            _check(r0 == r0Before && r1 == r1Before, "and leaves the reserves alone");
            _check(hook.totalShares() + hook.totalPending() == supplyBefore, "and the supply");
        } else {
            _check(out0 == d0 + r0Before && out1 == d1 + r1Before, "the last-exit sweep takes the whole pool");
            _check(r0 == 0 && r1 == 0 && hook.totalShares() == 0, "and resets it to empty");
        }
        _check(IERC20(address(ft)).balanceOf(address(hook)) == 0, "no FT is left stranded on the hook");
        _check(IERC20(Addresses.CNGN).balanceOf(address(hook)) == 0, "nor rwaFiat");
        _assertLedgerTracksCustody();
        sweepsLanded++;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Invariants                          */
    /*.•°:°.´+˚.*°.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @dev Exposed for `ssAMMInvariantTest.invariant_ledgerTracksCustody` to call
    /// without duplicating the read.
    function assertLedgerTracksCustody() external {
        _assertLedgerTracksCustody();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                            */
    /*.•°:°.´+˚.*°.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    function _legs(uint256 ftAmount, uint256 fiatAmount) internal view returns (uint256 a0, uint256 a1) {
        return ftIsCurrency0 ? (ftAmount, fiatAmount) : (fiatAmount, ftAmount);
    }

    function _add(address payer, address to, uint256 a0, uint256 a1) internal returns (uint256 minted) {
        uint256 held = hook.shares(to);
        PoolKey memory k = hook.poolKey();
        (address t0, address t1) = (V4Currency.unwrap(k.currency0), V4Currency.unwrap(k.currency1));
        vm.startPrank(payer);
        IERC20(t0).transfer(address(rentStub), a0);
        IERC20(t1).transfer(address(rentStub), a1);
        vm.stopPrank();
        rentStub.approve(t0, address(hook), a0);
        rentStub.approve(t1, address(hook), a1);
        _viaCore(abi.encodeCall(hook.addLiquidity, (_addParams(a0, a1, to))));
        return hook.shares(to) - held;
    }

    function _withdraw(address who, uint256 sharesOut) internal returns (uint256 out0, uint256 out1) {
        _viaCore(abi.encodeCall(hook.requestRemoveLiquidity, (who, sharesOut)));
        vm.warp(hook.unlockAt(who));
        BalanceDelta delta =
            abi.decode(_viaCore(abi.encodeCall(hook.removeLiquidity, (_removeParams(who)))), (BalanceDelta));
        (out0, out1) = (uint256(uint128(delta.amount0())), uint256(uint128(delta.amount1())));
    }

    function _viaCore(bytes memory data) internal returns (bytes memory) {
        return rentStub.run(address(hook), data);
    }

    function _addParams(uint256 a0, uint256 a1, address to)
        internal
        view
        returns (BaseCustomAccounting.AddLiquidityParams memory)
    {
        return BaseCustomAccounting.AddLiquidityParams({
            amount0Desired: a0,
            amount1Desired: a1,
            amount0Min: 0,
            amount1Min: 0,
            deadline: block.timestamp,
            tickLower: 0,
            tickUpper: 0,
            userInputSalt: bytes32(uint256(uint160(to)))
        });
    }

    function _removeParams(address owner) internal view returns (BaseCustomAccounting.RemoveLiquidityParams memory) {
        return BaseCustomAccounting.RemoveLiquidityParams({
            liquidity: 0,
            amount0Min: 0,
            amount1Min: 0,
            deadline: block.timestamp,
            tickLower: 0,
            tickUpper: 0,
            userInputSalt: bytes32(uint256(uint160(owner)))
        });
    }

    function _assertLedgerTracksCustody() internal {
        PoolKey memory k = hook.poolKey();
        (uint256 r0, uint256 r1) = hook.reserves();
        _check(_claims(k.currency0) == r0, "reserve0 is exactly the custody it claims");
        _check(_claims(k.currency1) == r1, "reserve1 is exactly the custody it claims");
    }

    function _assertPerShareClaimNeverFalls(uint256 r0Before, uint256 r1Before, uint256 supplyBefore) internal {
        (uint256 r0After, uint256 r1After) = hook.reserves();
        uint256 supplyAfter = hook.totalShares() + hook.totalPending();
        _check(
            Math.mulDiv(r0After, 1e18, supplyAfter) >= Math.mulDiv(r0Before, 1e18, supplyBefore),
            "the per-share claim on reserve0 never falls"
        );
        _check(Math.mulDiv(r1After, 1e18, supplyAfter) >= Math.mulDiv(r1Before, 1e18, supplyBefore), "and on reserve1");
    }

    /// @dev `D` never falls below where it was, measured in the swap's own argument order
    /// -- see `ssAMMRounding.t.sol`'s `_assertDNeverFalls` for why the fixed order is the
    /// wrong tool and why there is no upper bound here.
    function _assertDNeverFalls(bool zeroForOne, uint256 dBefore, bool dBeforeOk) internal {
        if (!dBeforeOk) return;
        (uint256 dAfter, bool dAfterOk) = _dOfForSwap(zeroForOne);
        if (!dAfterOk) return;
        _check(dAfter + D_SOLVE_NOISE_WEI >= dBefore, "a swap never lowers D beyond the solver's own noise");
    }

    function _dOfForSwap(bool zeroForOne) internal view returns (uint256 result, bool ok) {
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = _scalesOf();
        (uint256 x, uint256 y) = zeroForOne ? (r0 * s0, r1 * s1) : (r1 * s1, r0 * s0);
        try this.dExternal(x, y, SSAMM_A) returns (uint256 d_) {
            return (d_, true);
        } catch {
            return (0, false);
        }
    }

    /// @dev External wrapper so the measurement-only re-solve above can be caught:
    /// `ssAMMMath.d` is an internal pure library call, and `try/catch` only wraps external
    /// calls.
    function dExternal(uint256 x, uint256 y, uint256 a) external pure returns (uint256) {
        return ssAMMMath.d(x, y, a);
    }

    function _dOf() internal view returns (uint256) {
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = _scalesOf();
        return ssAMMMath.d(r0 * s0, r1 * s1, SSAMM_A);
    }

    function _priceOf() internal view returns (uint256) {
        uint256 supply = hook.totalShares() + hook.totalPending();
        if (supply == 0) return 0;
        return Math.mulDiv(_dOf(), 1e18, supply);
    }

    function _scalesOf() internal view returns (uint256 s0, uint256 s1) {
        PoolKey memory k = hook.poolKey();
        s0 = 10 ** (18 - IERC20Metadata(V4Currency.unwrap(k.currency0)).decimals());
        s1 = 10 ** (18 - IERC20Metadata(V4Currency.unwrap(k.currency1)).decimals());
    }

    function _claims(V4Currency currency) internal view returns (uint256) {
        return IPoolManager(Addresses.POOL_MANAGER).balanceOf(address(hook), currency.toId());
    }

    /// @dev Refuel every call: invariant depth runs far longer than the hand-rolled
    /// sequences' 4-16 steps, so topping up before EVERY action (cheap: `deal` sets
    /// rather than adds) is simpler and more robust than tracking when a prior call last
    /// refuelled.
    /// @dev `deal`, not `ft.mint`: this token's `mint` is gated to the address passed as its
    /// own constructor `metaVifi` argument, which is `ssAMMInvariantTest` (the contract that
    /// deployed it), not this Handler. `deal` writes the balance directly and needs no
    /// permission, exactly how the fiat leg is already funded below.
    function _refuel() internal {
        deal(address(ft), lp, 10_000 * FT_LEG, true);
        deal(address(ft), issuer, 10_000 * FT_LEG, true);
        deal(Addresses.CNGN, lp, 10_000 * FIAT_LEG, true);
        deal(Addresses.CNGN, issuer, 10_000 * FIAT_LEG, true);
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 ftReserve = ftIsCurrency0 ? r0 : r1;
        uint256 fiatReserve = ftIsCurrency0 ? r1 : r0;
        deal(address(ft), address(router), 10 * ftReserve + FT_LEG, true);
        deal(Addresses.CNGN, address(router), 10 * fiatReserve + FIAT_LEG, true);
    }

    function _ensureRow(address who) internal {
        if (hook.shares(who) != 0) return;
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        _add(who, who, a0, a1);
    }

    function _ensurePool() internal {
        (uint256 r0, uint256 r1) = hook.reserves();
        if (r0 != 0 && r1 != 0) return;
        (uint256 a0, uint256 a1) = _legs(FT_LEG, FIAT_LEG);
        _add(lp, lp, a0, a1);
    }
}

/// @notice The invariant entry point: sets up one pool exactly as `ssAMMRounding.t.sol`
/// does, points Foundry's invariant engine at `ssAMMHandler`'s five actions, and asserts
/// the stateless properties after every call the engine makes.
contract ssAMMInvariantTest is ForkFixture {
    ssAMMHook internal hook;
    FT internal ft;
    PoolKey internal key;
    bool internal ftIsCurrency0;
    ssAMMSwapRouter internal router;
    ssAMMHandler internal handler;

    uint256 internal constant SSAMM_A = 100;
    int24 internal constant TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        hook = _deployHookFor(SSAMM_A);
        ft = new FT("FT-NGN", "NGNV", address(this));
        (key, ftIsCurrency0) = _keyFor(address(ft), Addresses.CNGN, TICK_SPACING);
        IPoolManager(Addresses.POOL_MANAGER).initialize(key, _parityPriceX96());
        _bindToRentStub(hook);
        router = new ssAMMSwapRouter(IPoolManager(Addresses.POOL_MANAGER));

        handler = new ssAMMHandler(hook, key, ftIsCurrency0, router, ft, rentStub, lp, issuer);
        // One seeded deposit so the handler's first fuzzed call always has a real pool and
        // a real row to act on, rather than every run starting from an empty book.
        handler.deposit(1_000e18, 1_000e6, 0);

        // ONE FIXED SENDER, NOT FOUNDRY'S DEFAULT OF A FRESH RANDOM ADDRESS PER CALL. On a
        // fork every sender is an account read, and a random one is never in the RPC cache,
        // so the default spent thousands of archive-node reads per run and drew HTTP 429s
        // that failed the merge gate. No handler reads msg.sender, so one caller loses nothing.
        targetSender(makeAddr("invariantSender"));
        targetContract(address(handler));
        // EXPLICIT, NOT FOUNDRY'S DEFAULT "every external non-view function" SCAN. Making
        // `assertLedgerTracksCustody` non-view (the ghost-state fix above needed it to be
        // able to record a violation) made the default scan pick it up as a fifth fuzzable
        // action alongside the four real ones, spending fuzz depth on an internal check
        // helper instead of real protocol actions. Scoping to exactly the five intended
        // selectors is standard Foundry invariant practice regardless.
        bytes4[] memory selectors = new bytes4[](5);
        selectors[0] = ssAMMHandler.deposit.selector;
        selectors[1] = ssAMMHandler.swap.selector;
        selectors[2] = ssAMMHandler.withdraw.selector;
        selectors[3] = ssAMMHandler.claim.selector;
        selectors[4] = ssAMMHandler.donateAndSweep.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice The reserve ledger never decouples from the ERC-6909 custody it claims,
    /// across ANY sequence of calls the engine makes -- the Bunni v2 exploit's exact
    /// shape, checked after every single call rather than only inside each action.
    function invariant_ledgerTracksCustody() public {
        handler.assertLedgerTracksCustody();
    }

    /// @notice The supply never returns to zero while the pool holds anything: the hook's own
    /// `SSAMM_MINIMUM_LIQUIDITY` row at `address(0)` is the floor, seeded at genesis and spent
    /// only by the last-exit sweep, which empties the reserves in the same call.
    function invariant_supplyNeverBelowMinimum() public view {
        (uint256 r0, uint256 r1) = hook.reserves();
        if (r0 == 0 && r1 == 0 && hook.totalShares() == 0) return;
        assertGe(
            hook.totalShares() + hook.totalPending(),
            SSAMM_MINIMUM_LIQUIDITY,
            "the supply fell below the locked minimum"
        );
    }

    /// @notice THE ACTUAL ENFORCEMENT POINT for every assertion inside the handler's own
    /// actions (share-price monotonicity, D-never-falls, withdrawal/claim pro-rata, the
    /// per-share-claim and ledger-custody checks run mid-action). None of those are
    /// handler selectors themselves, so `foundry.toml`'s `fail_on_revert = false` -- correct
    /// for discarding an expected protocol refusal inside an action -- cannot discard a
    /// genuine violation recorded here: this function is not a target selector, so Foundry
    /// always checks it after every call, regardless of that setting.
    function invariant_handlerAssertionsHeld() public view {
        assertFalse(handler.ghost_violated(), handler.ghost_violationMessage());
    }

    /// @notice Every swap shape lands once from the seeded pool, at a few raw units and at pool size, so the campaign
    /// below never depends on the seed to reach a dust swap
    function test_handler_swapsLandInEveryShapeAtDustAndPoolSize() public {
        uint256 dustSeed = 4 * 7; // a multiple of DUST_ONE_IN: 7 raw units of the specified leg
        uint256 poolSeed = 1; // not a multiple: a size from a thousandth to a tenth of the specified leg
        for (uint256 direction = 0; direction < 2; direction++) {
            for (uint256 shape = 0; shape < 2; shape++) {
                handler.swap(dustSeed, direction, shape == 1);
                handler.swap(poolSeed, direction, shape == 1);
            }
        }
        assertEq(handler.swapsLanded(), 8, "every swap landed");
        assertEq(handler.dustSwapsLanded(), 4, "of them four of a few raw units");
        assertEq(handler.swapsRefused(), 0);
        assertEq(handler.unnamedSwapRefusals(), 0);
        assertFalse(handler.ghost_violated(), handler.ghost_violationMessage());
    }

    /// @notice Withdrawal, claim and sweep each run to their last assertion once from the seeded pool, so a path that
    /// always reverts fails here and the campaign below never depends on the seed to reach them
    function test_handler_withdrawClaimAndSweepLand() public {
        handler.withdraw(hook.shares(lp) / 2, 0);
        handler.claim(0);
        handler.donateAndSweep(1e18, 1e6);
        assertEq(handler.withdrawsLanded(), 1, "the withdrawal landed");
        assertEq(handler.claimsLanded(), 1, "the claim landed");
        assertEq(handler.sweepsLanded(), 1, "the sweep landed");
        assertFalse(handler.ghost_violated(), handler.ghost_violationMessage());
    }

    /// @notice The sweep that follows the last exit takes the whole pool, a branch the campaign reaches only when the
    /// holders have all left
    function test_handler_lastExitSweepLands() public {
        handler.withdraw(hook.shares(lp), 0);
        handler.donateAndSweep(1e18, 1e6);
        assertEq(handler.withdrawsLanded(), 1, "the withdrawal landed");
        assertEq(handler.sweepsLanded(), 1, "the sweep landed");
        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0 + r1, 0, "the sweep emptied the pool");
        assertFalse(handler.ghost_violated(), handler.ghost_violationMessage());
    }

    /// @notice A swap the pool refuses is refused with an error the design names for it, so a campaign cannot pass
    /// with every swap reverting for a reason nobody looked at
    function invariant_noUnnamedSwapRefusal() public view {
        assertEq(
            handler.unnamedSwapRefusals(),
            0,
            string.concat("a swap reverted with an unnamed error: ", vm.toString(handler.firstUnnamedSwapRefusal()))
        );
    }

    /// @notice A deposit the pool refuses is refused with an error the design names for it
    function invariant_noUnnamedDepositRefusal() public view {
        assertEq(
            handler.unnamedDepositRefusals(),
            0,
            string.concat(
                "a deposit reverted with an unnamed error: ", vm.toString(handler.firstUnnamedDepositRefusal())
            )
        );
    }

    /// @notice Logs what the last run landed, so a campaign that stopped reaching swaps is visible in `-vv` output
    function afterInvariant() public {
        emit log_named_uint("swaps landed", handler.swapsLanded());
        emit log_named_uint("dust swaps landed", handler.dustSwapsLanded());
        emit log_named_uint("swaps refused by name", handler.swapsRefused());
        emit log_named_uint("deposits landed", handler.depositsLanded());
        emit log_named_uint("deposits refused by name", handler.depositsRefused());
        emit log_named_uint("withdrawals landed", handler.withdrawsLanded());
        emit log_named_uint("claims landed", handler.claimsLanded());
        emit log_named_uint("sweeps landed", handler.sweepsLanded());
    }

    function _keyFor(address ftToken, address fiatToken, int24 tickSpacing)
        internal
        view
        returns (PoolKey memory k, bool ftFirst)
    {
        (V4Currency c0, V4Currency c1) = ftToken < fiatToken
            ? (V4Currency.wrap(ftToken), V4Currency.wrap(fiatToken))
            : (V4Currency.wrap(fiatToken), V4Currency.wrap(ftToken));
        ftFirst = V4Currency.unwrap(c0) == ftToken;
        k = PoolKey({currency0: c0, currency1: c1, fee: 0, tickSpacing: tickSpacing, hooks: hook});
    }

    /// @dev Value parity at cNGN's 6 decimals, `ssAMMHook.t.sol`'s own `_parityPriceX96`.
    function _parityPriceX96() internal view returns (uint160) {
        uint256 q192 = 1 << 192;
        uint256 ratioX192 = ftIsCurrency0 ? Math.mulDiv(1e6, q192, 1e18) : Math.mulDiv(1e18, q192, 1e6);
        return uint160(Math.sqrt(ratioX192));
    }
}
