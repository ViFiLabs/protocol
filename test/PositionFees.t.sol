// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/core/MetaVifi.sol";
import {ViFiFactory} from "src/core/ViFiFactory.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {SSAMMHook} from "src/hooks/SSAMMHook.sol";
import {VpammHook} from "src/hooks/VpammHook.sol";
import {ChainlinkRateSource} from "src/oracle/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/src/libraries/FullMath.sol";
import {FixedPoint128} from "v4-core/src/libraries/FixedPoint128.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";

/// @notice Drives `PoolManager.donate` the way any third party can: its own `unlock`, its own
/// callback, its own tokens. `PoolManager.donate` has no gate of its own, so the donor is a bare
/// contract with no protocol privileges, and the vpAMM door (D108) is what refuses it.
/// @dev It settles what the donation owes rather than relying on a sweep: `donate` returns the
/// caller's delta and the two legs are charged straight out of this contract's balance.
contract Donor is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    IPoolManager internal immutable poolManager;

    constructor(IPoolManager poolManager_) {
        poolManager = poolManager_;
    }

    function donate(PoolKey memory key, uint256 amount0, uint256 amount1) external {
        poolManager.unlock(abi.encode(key, amount0, amount1));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (PoolKey memory key, uint256 amount0, uint256 amount1) = abi.decode(data, (PoolKey, uint256, uint256));
        poolManager.donate(key, amount0, amount1, "");
        _settle(key.currency0);
        _settle(key.currency1);
        return "";
    }

    function _settle(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return;
        uint256 pay = uint256(-owed);
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).transfer(address(poolManager), pay);
        poolManager.settle();
    }
}

/// @notice `MetaVifi._feesOwed`, and why it stays a zero read (D109). The factory refuses a
/// `vpammFee` outright, so a donation was the only way `feeGrowthInside` could ever move on the
/// vpAMM, and the vpAMM door (D108) refuses every donation. So the position's fee growth never
/// moves, and `_feesOwed` reports zero on every mark.
/// @dev `_feesOwed` reproduces `Position.update`'s expression operand for operand: the same
/// `feeGrowthInside - feeGrowthInside*Last`, the same `uint128 liquidity`, the same `Q128`, inside
/// the same `unchecked` block (`lib/v4-core/src/libraries/Position.sol:92-97`). Its multiply cannot
/// overflow by TYPE, which the arithmetic test below pins at the widest input the types admit.
/// @dev THE DONATION TESTS THIS FILE USED TO CARRY ARE GONE WITH THE SURFACE THEY DROVE. They
/// measured how a donation's growth reached the mark, and no call can donate to the vpAMM now, so
/// reaching that state would mean fabricating it (AGENTS.md section 11).
contract PositionFeesTest is ForkFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    TestSwapper internal router;
    Donor internal donor;
    address internal rateSource;

    // `Expansion.t.sol`'s genesis sizing, reused rather than re-derived: the same currency
    // whose registration, mint and swap paths that suite already proves.
    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        donor = new Donor(IPoolManager(Addresses.POOL_MANAGER));
        meta.setFloatStrategy(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVarqHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev An expansion is how FT reaches a third party at all: the mint leg is paid to `to`,
    /// so the donor ends up holding tokens it bought rather than tokens it was handed. That is
    /// the honest way to fund a donation, and it is why `deal` is not used on the FT here.
    function _fundDonorWithFt(bytes32 id, uint256 usdcIn) internal returns (uint256 ftHeld) {
        fundUSDC(address(router), usdcIn);
        ftHeld = router.expansion(id, usdcIn, address(donor));
    }

    /// @dev The pool's own `feeGrowthInside` over the full range the core's position spans.
    function _feeGrowthInside(bytes32 id) internal view returns (uint256 fg0, uint256 fg1) {
        MetaVifi.Currency memory c = meta.currency(id);
        int24 spacing = c.vpammKey.tickSpacing;
        (fg0, fg1) = IPoolManager(Addresses.POOL_MANAGER)
            .getFeeGrowthInside(c.vpammKey.toId(), TickMath.minUsableTick(spacing), TickMath.maxUsableTick(spacing));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*               donate is shut, and fees stay zero           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice An unprivileged donor holding real FT is refused by the vpAMM door, and the
    /// position's fee growth stays at zero across swaps and the refused donation.
    /// @dev The vpAMM carries `vpammFee = 0`, so a swap cannot move fee growth either. The donor
    /// holds no role and bought its FT through an expansion, so the refusal is the door's alone.
    function test_donate_isRefusedAndFeeGrowthNeverMoves() public {
        bytes32 id = _createNgn();
        uint256 ftHeld = _fundDonorWithFt(id, EXPAND_IN);
        // A second expansion only to put a second vpAMM swap on the record; its FT is not used.
        _fundDonorWithFt(id, EXPAND_IN);

        MetaVifi.Currency memory c = meta.currency(id);
        (uint256 a0, uint256 a1) = c.ftIsCurrency0 ? (ftHeld, uint256(0)) : (uint256(0), ftHeld);
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(c.vpammKey.hooks),
                IHooks.beforeDonate.selector,
                abi.encodeWithSelector(VpammHook.UnauthorizedVpammDonation.selector, address(donor)),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        donor.donate(c.vpammKey, a0, a1);

        (uint256 fg0, uint256 fg1) = _feeGrowthInside(id);
        assertEq(fg0 + fg1, 0, "two swaps and a refused donation left no fee growth");
        (uint256 last0, uint256 last1) = _checkpoint(id);
        assertEq(last0 + last1, 0, "and the position's checkpoint is zero too, so _feesOwed reads zero");
    }

    /// @notice `FullMath.mulDiv(a, b, Q128)` with `a = type(uint256).max` and
    /// `b = type(uint128).max` does not revert, which is what says `require(denominator > prod1)`
    /// (`FullMath.sol:31`) is unreachable from `_feesOwed`. The fee-growth delta is a `uint256` and
    /// the liquidity is a `uint128`, so those two literals are the extreme call the function can
    /// ever be handed.
    /// @dev IT IS NOT A TEST OF `FullMath`. What is pinned is the CALL SHAPE `_feesOwed` uses:
    /// were the liquidity argument ever widened to `uint256`, or the denominator changed off
    /// `Q128`, this assertion is what stops the unreachability claim from going stale quietly.
    function test_feesOwed_arithmeticCannotOverflowAtAnyUint128Liquidity() public pure {
        uint256 widest = FullMath.mulDiv(type(uint256).max, type(uint128).max, FixedPoint128.Q128);
        assertLt(widest, type(uint256).max, "the widest admissible input lands strictly inside a uint256");
        assertGt(widest, 0, "not vacuous: it really computed the product");
    }

    /// @dev The position's own last-settled fee growth, read the way `_marks` reads it: under
    /// the core-owned key the mint used, salt `0` (D109).
    function _checkpoint(bytes32 id) internal view returns (uint256 last0, uint256 last1) {
        MetaVifi.Currency memory c = meta.currency(id);
        int24 spacing = c.vpammKey.tickSpacing;
        (, last0, last1) = IPoolManager(Addresses.POOL_MANAGER)
            .getPositionInfo(
                c.vpammKey.toId(),
                address(meta),
                TickMath.minUsableTick(spacing),
                TickMath.maxUsableTick(spacing),
                bytes32(0)
            );
    }
}
