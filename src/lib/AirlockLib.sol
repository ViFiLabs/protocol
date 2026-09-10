// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {SqrtPriceMath} from "v4-core/src/libraries/SqrtPriceMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {IPositionManager} from "v4-periphery/src/interfaces/IPositionManager.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {ExitMath} from "src/ExitMath.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";

/// @notice CANON'S AIRLOCK (`core-maths.md:415`), whole: the hub `H_U` and the three boundaries
/// that radiate from it, moved out of `MetaVifi` and reached by `DELEGATECALL`.
/// @dev IT IS ONE MECHANISM AND CANON SAYS SO IN AS MANY WORDS. §5.4 calls `H_U` "the one
/// corridor all vault capital crosses ... so there is exactly one boundary to audit", then names
/// the three boundaries radiating from it: `A_U <-> H_U`, the funding-neutral float leg;
/// `H_U <-> C_U`, the FX-keyed headroom pair P5/P6; and `H_U <-> XYZ`, the depth passages P7/P8.
/// The depth leg is the airlock's third boundary, not a separate domain, so the passages that
/// implement it live here rather than in a library of their own.
/// @dev `external` IS THE LEVER, exactly as in `WaterfallLib`: an `internal` library function is
/// inlined into its caller and removes nothing. See that file's header for the mechanism and
/// `docs/extraction-spike.md` for the measurement of every candidate seam.
/// @dev THE DEPTH LEG IS WHERE THE BYTES ARE, AND THE REASON IS `_priceFrame`. The three vpAMM
/// passages were three of its four callers; with them gone its only remaining consumer on
/// `MetaVifi` is `_positionAmounts`, and `via_ir` folds the pair -- so the leg removes more than
/// the three bodies it lifts. `_priceFrame` and `_fullRange` are copied in below rather than
/// called back, for the reason `WaterfallLib` copies `_headroom`: duplication costs the LIBRARY
/// bytes, and the library is nowhere near a limit.
/// @dev `_reserves` DELIBERATELY DID NOT COME. It is `contraction`'s read, so moving it would put
/// a `DELEGATECALL` on the hot path -- measured at +3,288 gas per exit for a fraction of the
/// bytes. It stays on `MetaVifi` with `_positionAmounts` and `_marks`.
/// @dev THE IMMUTABLES ARRIVE AS ARGUMENTS BECAUSE A DELEGATECALLED LIBRARY CANNOT READ THEM.
/// `usdc`, `poolManager`, `positionManager` and `rrMax` are baked into `MetaVifi`'s own bytecode,
/// not its storage, so every signature that needs one carries it.
/// @dev `aU` CANNOT BE A STORAGE POINTER -- Solidity takes one only to a reference type -- so
/// every float-touching passage takes it by value and RETURNS the new figure for `MetaVifi` to
/// write back. This is the seam where that hazard concentrates: `putFloat`, `drawFloat`,
/// `pushToHub` and `pullFromHub` all move it, and a dropped return compiles, type-checks and
/// silently stops moving money. Every one of those four call sites is mutation-tested.
/// @dev THE REGISTRY ENTRY ARRIVES AS A STORAGE POINTER. The three vpAMM passages read
/// `c.vpammKey`, `c.ftIsCurrency0` and `c.tokenId` and mutate nothing; the hub and headroom
/// passages write `c.hU` and `c.sU` through it, which is the whole of their rows.
library AirlockLib {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @dev Mints one full-range position through v4's `PositionManager` (D21) and returns
    /// the ERC-721 it came back as, the liquidity it holds, and what each leg ACTUALLY cost.
    /// `registerCurrency` sizes the parked books off those last two, so they are the point of
    /// this function as much as the position is.
    /// @dev THE PERIPHERY IS PAID EXACTLY, never over-funded and swept. `PositionManager`
    /// pays the pool out of its own balance whenever the settle action names it as payer
    /// (`payerIsUser = false`), which is what keeps Permit2 out of this path entirely --
    /// `PositionManager._pay` only reaches for Permit2 when the payer is somebody else. The
    /// alternative shape, hand it both whole legs and sweep the change back, would put FT
    /// and RT at a fourth address between the transfer and the sweep and would leave the
    /// core unable to say what settlement took without reading a balance. Both are the
    /// things this contract is built not to do.
    /// @dev Which means the cost has to be known BEFORE the call, and it is computed with
    /// v4's own `SqrtPriceMath` at the same rounding the pool charges at --
    /// `getAmount0Delta`/`getAmount1Delta` with `roundUp`, which is the branch `Pool.modifyLiquidity` takes for a positive
    /// `liquidityDelta` with the price inside the range, and full-range is exactly the
    /// condition that guarantees it is inside. This is rented arithmetic, not a local
    /// re-derivation of it: the pool and this function call the same library.
    /// @dev And it is SELF-CHECKING rather than trusted. The settle actions name explicit
    /// amounts, so if these numbers disagreed with what the pool charged in either
    /// direction the lock would close on a nonzero delta and v4 would revert
    /// `CurrencyNotSettled`. There is no quiet way for the parked books to be sized off a
    /// number settlement did not actually pay.
    /// @dev `amount0Max`/`amount1Max` are the COSTS computed just above, not the offer and not
    /// `type(uint128).max`. An earlier draft used the offer `(Y_F, X_R)` on the reasoning that
    /// the costs would be tautological; that reasoning was backwards. `SlippageCheck.validateMaxIn`
    /// tests the POOL's realised delta, not our arithmetic, so bounding at our computed cost is
    /// the STRONGER statement -- it refuses a pool that charges even one wei more than the
    /// figure we derived from its own `slot0` by its own `SqrtPriceMath`. The offer bound
    /// carried ~21,854 wei of slack and could not fire on any reachable state; this one fires
    /// on any disagreement at all, and there is no window for legitimate drift because both
    /// numbers come from one `slot0` read inside one transaction.
    /// @dev The deadline is `block.timestamp`. `checkDeadline` refuses a PAST deadline, so
    /// this is the tightest value that passes, and nothing looser would protect anything --
    /// there is no window between the price read and the mint for a deadline to bound.
    function mintVpamm(
        IPoolManager poolManager,
        IPositionManager positionManager,
        PoolKey memory key,
        bool ftIsCurrency0,
        uint256 ftLeg,
        uint256 rtLeg
    ) external returns (uint256 tokenId, uint128 liq, uint256 paid0, uint256 paid1) {
        (, int24 lower, int24 upper, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) =
            _priceFrame(poolManager, key);

        (uint256 offer0, uint256 offer1) = ftIsCurrency0 ? (ftLeg, rtLeg) : (rtLeg, ftLeg);
        liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
        paid0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, true);
        paid1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, true);

        // Read before the mint rather than `nextTokenId() - 1` after it: `MINT_POSITION` is
        // the first action in the batch, so the id it will take is the one standing now, and
        // reading it here does not depend on nothing else having minted in between.
        tokenId = positionManager.nextTokenId();

        IERC20(V4Currency.unwrap(key.currency0)).safeTransfer(address(positionManager), paid0);
        IERC20(V4Currency.unwrap(key.currency1)).safeTransfer(address(positionManager), paid1);

        bytes memory actions =
            abi.encodePacked(uint8(Actions.MINT_POSITION), uint8(Actions.SETTLE), uint8(Actions.SETTLE));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(
            key, lower, upper, liq, SafeCast.toUint128(paid0), SafeCast.toUint128(paid1), address(this), bytes("")
        );
        params[1] = abi.encode(key.currency0, paid0, false);
        params[2] = abi.encode(key.currency1, paid1, false);
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);
    }

    /// @dev The balanced push of canon's P7: tops the EXISTING position up with the largest
    /// slice `(rIn, fIn)` affords at the live price, and returns what each leg actually cost.
    /// `addDepth` debits the parked books by those two numbers, so they are the point of this
    /// function as much as the liquidity is.
    /// @dev `INCREASE_LIQUIDITY`, NOT `MINT_POSITION` (verified against
    /// `v4-periphery/src/libraries/Actions.sol:10`, and against `PositionManager._increase`
    /// at `:289`, which gates on `onlyIfApproved(msgSender(), tokenId)` — satisfied because
    /// this contract OWNS the ERC-721 `registerCurrency` minted). `mintVpamm` opens a
    /// currency's one position at genesis and cannot be reused: a second `MINT_POSITION`
    /// would open a SECOND position under a new `tokenId`, which every mark this contract
    /// takes — `_marks`, `_reserves`, `navLP` — would then be blind to, because each reads
    /// the pool under `bytes32(c.tokenId)` as the position's salt.
    /// @dev PRICE-PRESERVING BY CONSTRUCTION RATHER THAN BY ARITHMETIC. `modifyLiquidity`
    /// does not touch `slot0`, so `rho(id)` — which reads `sqrtPriceX96` — comes out
    /// bit-identical, and the slice is balanced at exactly the ratio the pool is standing at.
    /// This is canon's "the pool exchanges only balanced slices with [the parked layer], at
    /// the live `rho` (price-preserving)" (`core-maths.md:377`) rented rather than restated.
    /// @dev `getLiquidityForAmounts` IS CANON'S `min` (`:406`). It returns the smaller of the
    /// two legs' liquidities, so the leg in surplus simply does not bind and its remainder
    /// stays parked — fiat-surplus states leave the excess in `Z_F`, fiat-bound states leave
    /// it in `Z_R`, and neither is a branch here.
    /// @dev ZERO LIQUIDITY IS A NO-OP, NOT A REVERT, and that is canon's own empty-pool
    /// boundary (`:406`): "the balanced push is zero and the entire mint stays parked; P7
    /// does not revert and never opens a pool". `mintVpamm`'s `NoLiquidityMinted` is the
    /// opposite rule for the opposite call — a genesis that deployed nothing is a failure,
    /// a top-up that could not afford a unit of liquidity is not.
    /// @dev The costs are computed the way `mintVpamm` computes them and for the same
    /// reasons: v4's own `SqrtPriceMath` at the pool's own rounding (`roundUp`, the branch
    /// `Pool.modifyLiquidity` takes for a positive `liquidityDelta` in range), used as BOTH
    /// the settle amounts and the `amount0Max`/`amount1Max` slippage bounds. The pair is
    /// self-checking: settle exactly the wrong number in either direction and the lock closes
    /// on a nonzero delta, which v4 refuses with `CurrencyNotSettled`. That also means a
    /// FEE-BEARING vpAMM would revert here rather than mis-book the parked debit, and the
    /// fee is a REGISTRATION PARAMETER rather than a constant — `ViFiFactory:348` takes
    /// `p.vpammFee` straight into the `PoolKey`. Every currency this POC constructs passes
    /// zero, so `feesAccrued` is zero and the principal delta is the whole delta; a nonzero
    /// one is refused here rather than silently mis-debiting `Z_R`/`Z_F` by the fee.
    function pushVpamm(
        IPoolManager poolManager,
        IPositionManager positionManager,
        MetaVifi.Currency storage c,
        uint256 rIn,
        uint256 fIn
    ) external returns (uint256 rPaid, uint256 fPaid) {
        PoolKey memory key = c.vpammKey;
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = _priceFrame(poolManager, key);

        (uint256 offer0, uint256 offer1) = c.ftIsCurrency0 ? (fIn, rIn) : (rIn, fIn);
        uint128 liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
        if (liq == 0) return (0, 0);

        uint256 paid0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, true);
        uint256 paid1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, true);

        IERC20(V4Currency.unwrap(key.currency0)).safeTransfer(address(positionManager), paid0);
        IERC20(V4Currency.unwrap(key.currency1)).safeTransfer(address(positionManager), paid1);

        bytes memory actions =
            abi.encodePacked(uint8(Actions.INCREASE_LIQUIDITY), uint8(Actions.SETTLE), uint8(Actions.SETTLE));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(c.tokenId, liq, SafeCast.toUint128(paid0), SafeCast.toUint128(paid1), bytes(""));
        params[1] = abi.encode(key.currency0, paid0, false);
        params[2] = abi.encode(key.currency1, paid1, false);
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);

        (fPaid, rPaid) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
    }

    /// @dev The external door onto the balanced pull, for `MetaVifi.terminate`. `_removeDepth`
    /// above reaches the same body through the private form, which keeps P8's own pull an internal
    /// jump rather than a second `DELEGATECALL`.
    function pullVpamm(
        IPoolManager poolManager,
        IPositionManager positionManager,
        MetaVifi.Currency storage c,
        uint256 rWanted
    ) external returns (uint256 rGot, uint256 fGot) {
        return _pullVpamm(poolManager, positionManager, c, rWanted);
    }

    /// @dev The balanced pull of canon's P8, the exact mirror of `pushVpamm`: takes the
    /// slice of the position worth `rWanted` redemption tokens back into this contract, and
    /// returns what BOTH legs actually delivered.
    /// @dev `DECREASE_LIQUIDITY` + two explicit `TAKE`s (`Actions.sol:11` and `:43`).
    /// `TAKE_PAIR` would have swept the whole credit whatever it turned out to be, which is
    /// precisely the readback this contract refuses to book off: naming the amounts makes the
    /// call self-checking the way `pushVpamm`'s settles are — a credit larger than the two
    /// numbers below leaves a positive delta and v4 closes the lock with `CurrencyNotSettled`.
    /// The same numbers are passed as `amount0Min`/`amount1Min`, so the periphery's own
    /// `validateMinOut` refuses a pool that pays even one wei less.
    /// @dev THE LIQUIDITY IS DERIVED FROM THE R LEG ALONE, not from a pair of offers. P8's
    /// quantity is `Delta_R`; the fiat leg is whatever `rho` makes it, which is the definition
    /// of a balanced slice. `getLiquidityForAmount0`/`1` are the exact inverses of the
    /// `getAmountXDelta` used to price it back, so the round trip loses at most the one wei
    /// the floor discards.
    /// @dev IT DELIVERS AT MOST `rWanted`, NEVER MORE. v4 rounds a removal DOWN, so the
    /// caller must exercise what came back rather than what it asked for — favour-the-
    /// protocol, and the residue stays in the pool where it was already protocol-owned.
    function _pullVpamm(
        IPoolManager poolManager,
        IPositionManager positionManager,
        MetaVifi.Currency storage c,
        uint256 rWanted
    ) private returns (uint256 rGot, uint256 fGot) {
        PoolKey memory key = c.vpammKey;
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = _priceFrame(poolManager, key);

        // R is currency1 exactly when FT is currency0, so the leg that prices it is
        // `amount1` over `[sqrtLower, sqrtPrice]` and otherwise `amount0` over
        // `[sqrtPrice, sqrtUpper]` -- the two halves `getAmountsForLiquidity` reads back.
        uint128 liq = c.ftIsCurrency0
            ? LiquidityAmounts.getLiquidityForAmount1(sqrtLower, sqrtPriceX96, rWanted)
            : LiquidityAmounts.getLiquidityForAmount0(sqrtPriceX96, sqrtUpper, rWanted);
        if (liq == 0) return (0, 0);

        uint256 got0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, false);
        uint256 got1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, false);

        bytes memory actions =
            abi.encodePacked(uint8(Actions.DECREASE_LIQUIDITY), uint8(Actions.TAKE), uint8(Actions.TAKE));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(c.tokenId, liq, SafeCast.toUint128(got0), SafeCast.toUint128(got1), bytes(""));
        params[1] = abi.encode(key.currency0, address(this), got0);
        params[2] = abi.encode(key.currency1, address(this), got1);
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);

        (fGot, rGot) = c.ftIsCurrency0 ? (got0, got1) : (got1, got0);
    }

    /// @dev THE POSITION'S PRICE FRAME, in one place: the full-range ticks the position spans,
    /// both of their sqrt prices, the pool's id, and the price standing at `slot0` right now.
    /// The three passages above and `MetaVifi`'s `_reserves` and `_marks` all used to derive it
    /// for themselves, in two shapes that disagreed only about whether the two tick sqrt prices
    /// were worth a local, which left `_reserves` and `_marks` re-deriving them inside a
    /// `getAmountsForLiquidity` argument list. There is one answer to "what frame is this position
    /// marked in", so a sixth caller cannot pick a different one -- and since the extraction split
    /// the five callers across two files, that rule now binds across both: `MetaVifi._priceFrame`
    /// is the same function and a change to either is a change to both. The manager is an
    /// argument here because a delegatecalled library cannot read the caller's immutables.
    /// @dev HOISTING THE `slot0` READ ONE FRAME EARLIER CANNOT CHANGE A VALUE, and that is the
    /// one hazard worth naming rather than assuming. Three of the callers then MUTATE
    /// liquidity, but `modifyLiquidity` does not touch `slot0` -- stated in `pushVpamm`'s own
    /// "PRICE-PRESERVING BY CONSTRUCTION" docblock and again on `lockedD` -- so the price this
    /// reads is the price those calls run at wherever the read sits. The other two are `view`.
    /// @dev Takes the key by value rather than the currency, because `mintVpamm` runs at genesis
    /// with a key that is not in the registry yet.
    function _priceFrame(IPoolManager poolManager, PoolKey memory key)
        private
        view
        returns (PoolId pid, int24 lower, int24 upper, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96)
    {
        (lower, upper) = _fullRange(key.tickSpacing);
        sqrtLower = TickMath.getSqrtPriceAtTick(lower);
        sqrtUpper = TickMath.getSqrtPriceAtTick(upper);
        pid = key.toId();
        (sqrtPriceX96,,,) = poolManager.getSlot0(pid);
    }

    /// @dev The widest range the given tick spacing admits. Full-range is what makes the
    /// position a constant-product book over the whole price domain, so navLP() never has
    /// to reason about the position being out of range.
    /// @dev Takes the spacing rather than reading `vpammKey`, because each registry entry
    /// carries its own.
    function _fullRange(int24 spacing) private pure returns (int24 lower, int24 upper) {
        lower = TickMath.minUsableTick(spacing);
        upper = TickMath.maxUsableTick(spacing);
    }

    /// @dev CANON'S FLOAT LEG `A_U -> H_U` (`core-maths.md:417`), the first of the three
    /// boundaries. The row, the `M_U`-neutrality, and why the gate is the deployer's rather than
    /// the float strategy's are on `MetaVifi.pushToHub`, which is the door a caller meets; this is
    /// the effect alone. `maxDraw()` is not called -- it returns `aU`, which is the argument.
    /// @dev THE FLOAT IS RETURNED, NOT WRITTEN. See the file header: `aU` cannot be a storage
    /// pointer, so the caller writes back what this hands it.
    function pushToHub(MetaVifi.Currency storage c, uint256 aU, uint256 amount) external returns (uint256 newAU) {
        uint256 max = aU;
        if (amount > max) revert MetaVifi.DrawExceedsMax(amount, max);

        newAU = aU - amount;
        c.hU += amount;
    }

    /// @dev The same boundary in the other direction, and the half that carries canon's ACCESS
    /// INVARIANT (`core-maths.md:423`): "value committed to a VFE returns to the float solely via
    /// `H_U -> A_U`". Bounded by THIS entry's `c.hU` and nothing else, so one VFE's committed
    /// capital cannot be withdrawn against another's books. Reasoning on `MetaVifi.pullFromHub`.
    function pullFromHub(MetaVifi.Currency storage c, uint256 aU, uint256 amount) external returns (uint256 newAU) {
        if (amount > c.hU) revert MetaVifi.PullExceedsHub(amount, c.hU);

        c.hU -= amount;
        newAU = aU + amount;
    }

    /// @dev CANON'S P6 (`core-maths.md:420`), the deploy half of the second boundary
    /// `H_U <-> C_U`. `Delta C_U = +d` follows from `C_U = S_U - S_R` rather than from a second
    /// write -- there is no `cU` ledger. Row and gating rationale on
    /// `MetaVifi.deployHubToHeadroom`.
    function deployHubToHeadroom(MetaVifi.Currency storage c, uint256 d) external {
        if (d > c.hU) revert MetaVifi.PullExceedsHub(d, c.hU);

        _deployToHeadroom(c, d);
    }

    /// @dev CANON'S P5 (`core-maths.md:419`), the convert half of `H_U <-> C_U`: harvests the
    /// purse's excess over `RR^max` back to the hub. `e = S_U - RR^max * S_R` is canon's
    /// `e = C_U - (RR^max - 1) S_R` with `C_U = S_U - S_R` substituted, which removes the
    /// intermediate that would underflow below par. The retained leg rounds UP so the purse is
    /// left at or above the cap, never a unit under. Full reasoning, including why the call is
    /// permissionless, on `MetaVifi.convertExcessHeadroom`.
    /// @dev `rrMax` IS AN ARGUMENT BECAUSE IT IS AN IMMUTABLE. A delegatecalled library runs in
    /// the caller's storage but cannot reach a value baked into the caller's bytecode.
    function convertExcessHeadroom(MetaVifi.Currency storage c, uint256 rrMax) external returns (uint256 e) {
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        uint256 retained = Math.mulDiv(rrMax, sR, 1e18, Math.Rounding.Ceil); // RR^max * S_R
        if (c.sU <= retained) revert MetaVifi.HeadroomWithinCap(_rr(c), rrMax);

        e = c.sU - retained; // (S_U - S_R) - (RR^max - 1) S_R
        c.sU -= e;
        c.hU += e;
    }

    /// @dev Canon's P6 effect. A private copy of `MetaVifi._deployToHeadroom`, which stays because
    /// `registerCurrency` composes the same row onto the float leg to reach canon's genesis state
    /// (Definition 10, `core-maths.md:566`). Two lines, no arithmetic. THE BOUND LIVES IN THE
    /// CALLERS, as it does there.
    function _deployToHeadroom(MetaVifi.Currency storage c, uint256 d) private {
        c.hU -= d;
        c.sU += d;
    }

    /// @dev `RR = S_U/S_R` in WAD, for `convertExcessHeadroom`'s refusal payload alone. A private
    /// copy of `MetaVifi.rr`, which is public ABI and stays; the `_currency` lookup that getter
    /// also does has already been paid for by the door, so this takes the entry.
    function _rr(MetaVifi.Currency storage c) private view returns (uint256) {
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (sR == 0) return type(uint256).max;
        return Math.mulDiv(c.sU, 1e18, sR);
    }

    /// @dev CANON'S P8 (`core-maths.md:407`), the de-risk half of the third boundary
    /// `H_U <-> XYZ`: `XYZ -> H_U` = *balanced pull* o *exercise-from-parked*. The row, the
    /// parked-drains-first routing discipline, the no-naked-burn guard and the removal bound are
    /// all on `MetaVifi.removeDepth`, the door a deployer meets.
    /// @dev IT IS THE DOOR FOR BOTH CALLERS, WITH NO GATE OF ITS OWN, which is the rule
    /// `notTerminated`'s own docblock states -- "IT GATES THE DOORS AND NOT THE ROWS".
    /// `MetaVifi.removeDepth` takes the gate. `realizeForLoss` cannot be refused by it (it is
    /// registry-wide, not addressed to one VFE) and does not need it: `liquidCapacity` returns
    /// zero for a terminated entry, so the driver's share for one is zero and the call is never
    /// made. Canon's stage 3a "introduces **no new primitive** -- it is a composition of P8,
    /// Theorem 2, and the write-down rows" (`:429`), and one door for both callers is what makes
    /// that literally true rather than approximately: a second copy of the two legs is how the
    /// next correction to the exercise lands in one of them.
    function removeDepth(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        IPositionManager positionManager,
        bytes32 id,
        uint256 rOut
    ) external returns (uint256 rExercised, uint256 usdcToHub) {
        return _removeDepth(currencies, poolManager, positionManager, id, rOut);
    }

    /// @dev P8's two legs. Private rather than the external door above so that neither leg pays a
    /// second `DELEGATECALL` to reach the balanced pull.
    function _removeDepth(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        IPositionManager positionManager,
        bytes32 id,
        uint256 rOut
    ) private returns (uint256 rExercised, uint256 usdcToHub) {
        MetaVifi.Currency storage c = _currency(currencies, id);
        // P_R, inlined for the reason `contraction` inlines it: `pR(id)` would repeat the
        // `_currency` lookup this line has already paid for. Read before anything moves; the
        // balanced pull below is supply-neutral, so it is the same number afterwards.
        uint256 rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());

        uint256 fromParked = Math.min(rOut, c.zR);
        rExercised = fromParked;

        // === LEG 1: the balanced pull, and only for what the parked book could not cover.
        uint256 fromPool = rOut - fromParked;
        if (fromPool > 0) {
            uint256 residual = _residualDepth(currencies, poolManager, positionManager, id);
            if (fromPool > residual) revert MetaVifi.RemovalExceedsResidual(fromPool, residual);

            (uint256 rPulled, uint256 fPulled) = _pullVpamm(poolManager, positionManager, c, fromPool);
            c.zR += rPulled;
            c.zF += fPulled;
            rExercised = fromParked + rPulled;
        }

        // === LEG 2: exercise from parked. Canon's row, and the only door `Z_R` leaves by.
        uint256 requiredF = Math.mulDiv(rExercised, rate, 1e18); // r * P_R
        // Cannot be hoisted into the requirements block: the pull above is what tops `Z_F` up
        // to `r*P_R`, so the question is only answerable on the post-pull state. A revert
        // unwinds the pull with it, so nothing is half-executed either way.
        if (requiredF > c.zF) revert MetaVifi.ParkedFiatShortfall(requiredF, c.zF);

        usdcToHub = rExercised / USDC_TO_WAD;
        c.zR -= rExercised;
        c.zF -= requiredF;
        c.sU -= usdcToHub;
        c.hU += usdcToHub;
        _burn(c, requiredF, rExercised);

        // FRE-PI's P step, as in `addDepth`.
        _assertRLocation(poolManager, c);
    }

    /// @dev Canon's VARQ redeem leg (`core-maths.md:347`) -- a private copy of `MetaVifi._burn`,
    /// which keeps its own for `contraction` and `terminate`. Two lines and no arithmetic, so the
    /// copy carries no formula that could drift from the original.
    function _burn(MetaVifi.Currency storage c, uint256 ftAmount, uint256 rtAmount) private {
        c.ft.burn(address(this), ftAmount); // only the exercised fiat leaves supply
        c.rt.burn(address(this), rtAmount); // VARQ redeem: the R bought back is exercised, not parked
    }

    /// @dev FRE-PI's P step for every operation that moves R: canon's R-location invariant
    /// `S_R = X_R + Z_R` (`core-maths.md:150`). A private copy of `MetaVifi._assertRLocation`,
    /// which keeps its own for `expansion`, `contraction` and `terminate`; `poolManager` is an
    /// argument because it is an immutable. `totalSupply()` is read twice rather than hoisted, as
    /// in the original: the second read is the revert's own argument.
    function _assertRLocation(IPoolManager poolManager, MetaVifi.Currency storage c) private view {
        uint256 pooled = c.rt.balanceOf(address(poolManager));
        if (c.rt.totalSupply() != pooled + c.zR) {
            revert MetaVifi.RLocationInvariantViolated(c.rt.totalSupply(), pooled + c.zR);
        }
    }

    /// @dev The position's own read as `(X_R, Y_F)` in WAD, always off LIQUIDITY and never off a
    /// token balance -- a balance is a donation away from wrong. A private copy of
    /// `MetaVifi._positionAmounts`, which keeps its own for `_reserves` and `_marks`; the full
    /// account of the eight returns and the fee-growth checkpoints is there.
    function _positionAmounts(IPoolManager poolManager, IPositionManager positionManager, MetaVifi.Currency storage c)
        private
        view
        returns (uint256 xR, uint256 yF, PoolId pid, int24 lower, int24 upper, uint128 liq, uint256 f0, uint256 f1)
    {
        uint160 sqrtLower;
        uint160 sqrtUpper;
        uint160 sqrtPriceX96;
        (pid, lower, upper, sqrtLower, sqrtUpper, sqrtPriceX96) = _priceFrame(poolManager, c.vpammKey);
        (liq, f0, f1) = poolManager.getPositionInfo(pid, address(positionManager), lower, upper, bytes32(c.tokenId));
        (uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(sqrtPriceX96, sqrtLower, sqrtUpper, liq);
        (yF, xR) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
    }

    /// @dev The two-value door onto the read above, principal only. Copy of `MetaVifi._reserves`,
    /// which stays because `contraction` reads it on the hot path -- see the file header for why
    /// moving that one was refused.
    function _reserves(IPoolManager poolManager, IPositionManager positionManager, MetaVifi.Currency storage c)
        private
        view
        returns (uint256 xR, uint256 yF)
    {
        (xR, yF,,,,,,) = _positionAmounts(poolManager, positionManager, c);
    }

    /// @dev Canon's removal bound `Delta_R <= S^res_R` (Definition 8, `core-maths.md:379`; the
    /// bound itself at `:385`), so the pool retains at least `Delta^max_R = x(W_F)` -- the
    /// redemption depth the whole circulating supply would consume if it contracted at once. It
    /// reads on the POOL leg alone: parked R is not purchasable, so spending it cannot degrade
    /// what a departing holder can buy (canon's guard (b), `:409`).
    /// @dev IT IS A PRIVATE COPY AND `MetaVifi.residualDepth` IS STILL THE PUBLIC ANSWER, which
    /// `liquidCapacity` also reads. The two must agree to the unit or `removeDepth`'s refusal
    /// boundary would stop matching the number the getter publishes; both call the same
    /// `ExitMath.optimalR` root on the same reserves, and `Depth.t.sol` exercises the pairing
    /// through the refusal.
    function _residualDepth(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        IPositionManager positionManager,
        bytes32 id
    ) private view returns (uint256) {
        MetaVifi.Currency storage c = _currency(currencies, id);
        (uint256 xR, uint256 yF) = _reserves(poolManager, positionManager, c);
        uint256 sF = c.ft.totalSupply();
        uint256 wF = sF - yF - c.zF; // what is neither pooled nor parked
        uint256 deltaMaxR = ExitMath.optimalR(wF, xR, yF, Math.mulDiv(sF, 1e18, c.rt.totalSupply()));
        return xR > deltaMaxR ? xR - deltaMaxR : 0;
    }

    /// @dev Reverts `UnknownCurrency` for an id `registerCurrency` has never written; `ft` is the
    /// sentinel. Copy of `MetaVifi._currency`, which has nineteen callers of its own and is one of
    /// the members the spike measured as unmovable for that reason.
    function _currency(mapping(bytes32 => MetaVifi.Currency) storage currencies, bytes32 id)
        private
        view
        returns (MetaVifi.Currency storage c)
    {
        c = currencies[id];
        if (address(c.ft) == address(0)) revert MetaVifi.UnknownCurrency(id);
    }
}
