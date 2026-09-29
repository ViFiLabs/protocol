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
import {ExitMath} from "src/math/ExitMath.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";

/// @notice CANON'S AIRLOCK (`core-maths.md:415`), whole: the hub `H_U` and the three boundaries
/// that radiate from it, moved out of `MetaVifi` and reached by `DELEGATECALL`.
/// @dev IT IS ONE MECHANISM AND CANON SAYS SO IN AS MANY WORDS. Section 5.4 calls `H_U` "the one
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

    uint256 internal constant EPSILON = 1e9; // 1e-9, WAD

    /// @dev The three `PositionManager.modifyLiquidities` batches, each grouped into a struct so
    /// the helper that builds and encodes it runs in a two-slot frame (`positionManager` and this
    /// pointer). The ABI encoder for the batch is inline assembly in the optimizer-off, `viaIR`-off
    /// build `forge coverage` compiles with, and it needs stack headroom its caller does not have
    /// when the operands are separate arguments.
    struct MintParams {
        PoolKey key;
        int24 lower;
        int24 upper;
        uint256 tokenId;
        uint128 liq;
        uint256 paid0;
        uint256 paid1;
    }

    struct IncreaseParams {
        PoolKey key;
        uint256 tokenId;
        uint128 liq;
        uint256 paid0;
        uint256 paid1;
    }

    struct DecreaseParams {
        PoolKey key;
        uint256 tokenId;
        uint128 liq;
        uint256 got0;
        uint256 got1;
    }

    /// @dev Mints one full-range position through v4's `PositionManager` and returns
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
        int24 lower;
        int24 upper;
        (lower, upper, liq, paid0, paid1) = _mintAmounts(poolManager, key, ftIsCurrency0, ftLeg, rtLeg);

        // Read before the mint rather than `nextTokenId() - 1` after it: `MINT_POSITION` is
        // the first action in the batch, so the id it will take is the one standing now, and
        // reading it here does not depend on nothing else having minted in between.
        tokenId = positionManager.nextTokenId();

        MintParams memory mc;
        mc.key = key;
        mc.lower = lower;
        mc.upper = upper;
        mc.tokenId = tokenId;
        mc.liq = liq;
        mc.paid0 = paid0;
        mc.paid1 = paid1;
        _mintPosition(positionManager, mc);
    }

    /// @dev The liquidity and per-leg cost of the genesis mint, sized off one `slot0` read. Split
    /// from `mintVpamm` so its frame carries only the result: the price frame and the two offers
    /// do not need to survive into `modifyLiquidities`, and holding them there overflows the
    /// stack in the optimizer-off, `viaIR`-off build `forge coverage` compiles with.
    function _mintAmounts(
        IPoolManager poolManager,
        PoolKey memory key,
        bool ftIsCurrency0,
        uint256 ftLeg,
        uint256 rtLeg
    ) private view returns (int24 lower, int24 upper, uint128 liq, uint256 paid0, uint256 paid1) {
        uint160 sqrtLower;
        uint160 sqrtUpper;
        uint160 sqrtPriceX96;
        (, lower, upper, sqrtLower, sqrtUpper, sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);
        {
            (uint256 offer0, uint256 offer1) = ftIsCurrency0 ? (ftLeg, rtLeg) : (rtLeg, ftLeg);
            liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
        }
        paid0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, true);
        paid1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, true);
    }

    /// @dev Builds and sends `mintVpamm`'s `MINT_POSITION` batch. Split out for the reason
    /// `_increaseVpamm` is: the caller keeps no batch locals in its frame.
    function _mintPosition(IPositionManager positionManager, MintParams memory mc) private {
        IERC20(V4Currency.unwrap(mc.key.currency0)).safeTransfer(address(positionManager), mc.paid0);
        IERC20(V4Currency.unwrap(mc.key.currency1)).safeTransfer(address(positionManager), mc.paid1);

        bytes memory actions =
            abi.encodePacked(uint8(Actions.MINT_POSITION), uint8(Actions.SETTLE), uint8(Actions.SETTLE));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(
            mc.key,
            mc.lower,
            mc.upper,
            mc.liq,
            SafeCast.toUint128(mc.paid0),
            SafeCast.toUint128(mc.paid1),
            address(this),
            bytes("")
        );
        params[1] = abi.encode(mc.key.currency0, mc.paid0, false);
        params[2] = abi.encode(mc.key.currency1, mc.paid1, false);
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
        (uint128 liq, uint256 paid0, uint256 paid1) = _pushAmounts(poolManager, key, c.ftIsCurrency0, rIn, fIn);
        if (liq == 0) return (0, 0);

        IncreaseParams memory ic;
        ic.key = key;
        ic.tokenId = c.tokenId;
        ic.liq = liq;
        ic.paid0 = paid0;
        ic.paid1 = paid1;
        _increaseVpamm(positionManager, ic);

        (fPaid, rPaid) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
    }

    /// @dev The liquidity and per-leg cost of the balanced push, sized off one `slot0` read. Split
    /// from `pushVpamm` for the reason `_mintAmounts` is split from `mintVpamm`: the caller's frame
    /// carries only the result, not the price frame and the two offers.
    function _pushAmounts(IPoolManager poolManager, PoolKey memory key, bool ftIsCurrency0, uint256 rIn, uint256 fIn)
        private
        view
        returns (uint128 liq, uint256 paid0, uint256 paid1)
    {
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);
        {
            (uint256 offer0, uint256 offer1) = ftIsCurrency0 ? (fIn, rIn) : (rIn, fIn);
            liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
        }
        if (liq == 0) return (0, 0, 0);

        paid0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, true);
        paid1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, true);
    }

    /// @dev Builds and sends `pushVpamm`'s `INCREASE_LIQUIDITY` batch. Split out so the caller
    /// keeps no batch locals in its frame.
    function _increaseVpamm(IPositionManager positionManager, IncreaseParams memory ic) private {
        IERC20(V4Currency.unwrap(ic.key.currency0)).safeTransfer(address(positionManager), ic.paid0);
        IERC20(V4Currency.unwrap(ic.key.currency1)).safeTransfer(address(positionManager), ic.paid1);

        bytes memory actions =
            abi.encodePacked(uint8(Actions.INCREASE_LIQUIDITY), uint8(Actions.SETTLE), uint8(Actions.SETTLE));
        bytes[] memory params = new bytes[](3);
        params[0] =
            abi.encode(ic.tokenId, ic.liq, SafeCast.toUint128(ic.paid0), SafeCast.toUint128(ic.paid1), bytes(""));
        params[1] = abi.encode(ic.key.currency0, ic.paid0, false);
        params[2] = abi.encode(ic.key.currency1, ic.paid1, false);
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);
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

    /// @dev Canon's shared P1/P7 mint leg. `usdcIn` uses 6 decimals; both returned token amounts use 18 decimals.
    /// The caller supplies the funding. The oracle sets the fiat leg; the pre-mint purse bounds the R subsidy.
    function mintLegs(MetaVifi.Currency storage c, bytes32 id, uint256 usdcIn)
        external
        returns (uint256 ftOut, uint256 rtOut)
    {
        uint256 rate = c.rateSource.rate(id);
        uint256 deltaU = usdcIn * USDC_TO_WAD;
        ftOut = Math.mulDiv(deltaU, rate, 1e18);
        rtOut = _fundedR(c, deltaU, _lambda(c, id, rate));

        c.sU += usdcIn;
        c.zR += rtOut;
        c.zF += ftOut;
        c.ft.mint(address(this), ftOut);
        c.rt.mint(address(this), rtOut);
    }

    /// @dev Returns the WAD funding factor at the supplied WAD oracle rate. This quote does not apply the trade-size cap.
    function lambda(MetaVifi.Currency storage c, bytes32 id, uint256 rate) external view returns (uint256) {
        return _lambda(c, id, rate);
    }

    function _lambda(MetaVifi.Currency storage c, bytes32 id, uint256 rate) private view returns (uint256) {
        if (rate == 0) revert MetaVifi.ReferenceRateZero();
        // Definition 9: hold the fiat rate but stop both subsidy and throttle on stale data.
        if (c.rateSource.isStale(id)) return 1e18;
        uint256 sR = c.rt.totalSupply();
        uint256 protocolRate = Math.mulDiv(c.ft.totalSupply(), 1e18, sR);
        uint256 fr = Math.mulDiv(protocolRate, 1e18, rate);
        if (fr > 1e18 && CoreLib.headroom(c) * USDC_TO_WAD <= Math.mulDiv(sR, EPSILON, 1e18)) return 1e18;
        return fr;
    }

    /// @dev I2 caps R issuance at deltaU + min(deltaU * (lambda - 1), C_U), in WAD units.
    /// Read the purse before mint effects. A lambda at or below par spends no subsidy.
    function _fundedR(MetaVifi.Currency storage c, uint256 deltaU, uint256 lam) private view returns (uint256) {
        uint256 issued = Math.mulDiv(deltaU, lam, 1e18);
        if (lam <= 1e18) return issued;
        uint256 budget = CoreLib.headroom(c) * USDC_TO_WAD;
        return issued - deltaU > budget ? deltaU + budget : issued;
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
        (uint128 liq, uint256 got0, uint256 got1) = _pullAmounts(poolManager, key, c.ftIsCurrency0, rWanted);
        if (liq == 0) return (0, 0);

        DecreaseParams memory dc;
        dc.key = key;
        dc.tokenId = c.tokenId;
        dc.liq = liq;
        dc.got0 = got0;
        dc.got1 = got1;
        _decreaseVpamm(positionManager, dc);

        (fGot, rGot) = c.ftIsCurrency0 ? (got0, got1) : (got1, got0);
    }

    /// @dev The liquidity and both legs of the balanced pull, sized off one `slot0` read. Split
    /// from `_pullVpamm` for the reason `_pushAmounts` is split from `pushVpamm`.
    function _pullAmounts(IPoolManager poolManager, PoolKey memory key, bool ftIsCurrency0, uint256 rWanted)
        private
        view
        returns (uint128 liq, uint256 got0, uint256 got1)
    {
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);

        // R is currency1 exactly when FT is currency0, so the leg that prices it is
        // `amount1` over `[sqrtLower, sqrtPrice]` and otherwise `amount0` over
        // `[sqrtPrice, sqrtUpper]` -- the two halves `getAmountsForLiquidity` reads back.
        liq = ftIsCurrency0
            ? LiquidityAmounts.getLiquidityForAmount1(sqrtLower, sqrtPriceX96, rWanted)
            : LiquidityAmounts.getLiquidityForAmount0(sqrtPriceX96, sqrtUpper, rWanted);
        if (liq == 0) return (0, 0, 0);

        got0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, liq, false);
        got1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, liq, false);
    }

    /// @dev Builds and sends `_pullVpamm`'s `DECREASE_LIQUIDITY` and two `TAKE`s. Split out so the
    /// caller keeps no batch locals in its frame.
    function _decreaseVpamm(IPositionManager positionManager, DecreaseParams memory dc) private {
        bytes memory actions =
            abi.encodePacked(uint8(Actions.DECREASE_LIQUIDITY), uint8(Actions.TAKE), uint8(Actions.TAKE));
        bytes[] memory params = new bytes[](3);
        params[0] = abi.encode(dc.tokenId, dc.liq, SafeCast.toUint128(dc.got0), SafeCast.toUint128(dc.got1), bytes(""));
        params[1] = abi.encode(dc.key.currency0, address(this), dc.got0);
        params[2] = abi.encode(dc.key.currency1, address(this), dc.got1);
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);
    }

    /// @dev CANON'S FLOAT LEG `A_U -> H_U` (`core-maths.md:417`), the first of the three
    /// boundaries. The row, the `M_U`-neutrality, and why the gate is the Allocator's rather than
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

        CoreLib.deployToHeadroom(c, d);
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
        if (c.sU <= retained) revert MetaVifi.HeadroomWithinCap(CoreLib.rr(c), rrMax);

        e = c.sU - retained; // (S_U - S_R) - (RR^max - 1) S_R
        c.sU -= e;
        c.hU += e;
    }

    /// @dev CANON'S P8 (`core-maths.md:407`), the de-risk half of the third boundary
    /// `H_U <-> XYZ`: `XYZ -> H_U` = *balanced pull* o *exercise-from-parked*. The row, the
    /// parked-drains-first routing discipline, the no-naked-burn guard and the removal bound are
    /// all on `MetaVifi.removeDepth`, the door an Allocator meets.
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
        MetaVifi.Currency storage c = CoreLib.currency(currencies, id);
        // P_R, inlined for the reason `contraction` inlines it: `pR(id)` would repeat the
        // `_currency` lookup this line has already paid for. Read before anything moves; the
        // balanced pull below is supply-neutral, so it is the same number afterwards.
        uint256 rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());

        uint256 fromParked = Math.min(rOut, c.zR);
        rExercised = fromParked;

        // === LEG 1: the balanced pull, and only for what the parked book could not cover.
        uint256 fromPool = rOut - fromParked;
        if (fromPool > 0) {
            uint256 residual = CoreLib.residualDepth(currencies, poolManager, positionManager, id);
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
        CoreLib.burn(c, requiredF, rExercised);

        // FRE-PI's P step, as in `addDepth`.
        CoreLib.assertRLocation(poolManager, c);
    }
}
