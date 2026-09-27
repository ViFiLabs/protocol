// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MetaVifi, USDC_TO_WAD, IssAMMHook} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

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
/// `MetaVifi` is `_reserves`, and `via_ir` folds the pair -- so the leg removes more than
/// the three bodies it lifts. `_priceFrame` and `_fullRange` are copied in below rather than
/// called back, for the reason `WaterfallLib` copies `_headroom`: duplication costs the LIBRARY
/// bytes, and the library is nowhere near a limit.
/// @dev `_reserves` DELIBERATELY DID NOT COME. It is `contraction`'s read, so moving it would put
/// a `DELEGATECALL` on the hot path -- measured at +3,288 gas per exit for a fraction of the
/// bytes. It stays on `MetaVifi`; `_marks` reads the position through `CoreLib.reserves`.
/// @dev THE IMMUTABLES ARRIVE AS ARGUMENTS BECAUSE A DELEGATECALLED LIBRARY CANNOT READ THEM.
/// `usdc`, `poolManager` and `rrMax` are baked into `MetaVifi`'s own bytecode, not its storage,
/// so every signature that needs one carries it.
/// @dev THE CORE OWNS ITS vpAMM POSITION DIRECTLY (D109). The three vpAMM passages call
/// `PoolManager.modifyLiquidity` from `MetaVifi`'s context with salt `0`. These are external
/// library functions, so `address(this)` is the core. They settle the core's own deltas
/// before returning. They assume a lock is already open: `VifiKeeper` opens it (D104), and outside
/// one v4 reverts `ManagerLocked`. The vpAMM door (D108) admits the core's adds and refuses every
/// donation, so each delta the passages settle is principal alone.
/// @dev `aU` CANNOT BE A STORAGE POINTER -- Solidity takes one only to a reference type -- so
/// every float-touching passage takes it by value and RETURNS the new figure for `MetaVifi` to
/// write back. This is the seam where that hazard concentrates: `putFloat`, `drawFloat`,
/// `pushToHub` and `pullFromHub` all move it, and a dropped return compiles, type-checks and
/// silently stops moving money. Every one of those four call sites is mutation-tested.
/// @dev THE REGISTRY ENTRY ARRIVES AS A STORAGE POINTER. The three vpAMM passages read
/// `c.vpammKey` and `c.ftIsCurrency0` and mutate nothing; the hub and headroom passages write
/// `c.hU` and `c.sU` through it, which is the whole of their rows.
library AirlockLib {
    using SafeERC20 for IERC20;

    uint256 internal constant EPSILON = 1e9; // 1e-9, WAD

    /// @dev `registerCurrency`'s three key checks, reached by `DELEGATECALL` so the VARQ key's
    /// check fits under EIP-170. The reasoning for each clause is in `registerCurrency`. The
    /// vpAMM key must pair `{ft, rt}` sorted, agree with `ftIsCurrency0` and name the factory's
    /// vpAMM door; the ssAMM key must pair `{ft, rwaFiat}` and the VARQ key `{ft, usdc}` at fee 0,
    /// each naming a hook that reports that exact key as its own.
    /// @dev THE DOOR IS READ OFF THE BOUND FACTORY, which checked its bits at construction, so it
    /// is never zero and the equality alone refuses a hookless key (D108). `address(this)` is the
    /// core here, since this runs by `DELEGATECALL`.
    function checkKeys(bytes32 id, MetaVifi.Currency memory c, address usdc) external view {
        (address lo, address hi) = _sorted(address(c.ft), address(c.rt));
        if (
            V4Currency.unwrap(c.vpammKey.currency0) != lo || V4Currency.unwrap(c.vpammKey.currency1) != hi
                || c.ftIsCurrency0 != (lo == address(c.ft))
                || address(c.vpammKey.hooks) != ViFiFactory(MetaVifi(address(this)).factory()).vpammHook()
        ) revert MetaVifi.KeyMismatch(id);
        _checkHookKey(id, c.ssammKey, address(c.ft), c.rwaFiat);
        if (c.varqKey.fee != 0) revert MetaVifi.KeyMismatch(id);
        _checkHookKey(id, c.varqKey, address(c.ft), usdc);
    }

    /// @dev One hooked key: `{a, b}` sorted, a hook named, and the key that hook is bound to.
    function _checkHookKey(bytes32 id, PoolKey memory key, address a, address b) private view {
        (address lo, address hi) = _sorted(a, b);
        address hook = address(key.hooks);
        if (
            hook == address(0) || V4Currency.unwrap(key.currency0) != lo || V4Currency.unwrap(key.currency1) != hi
                || PoolId.unwrap(PoolIdLibrary.toId(IssAMMHook(hook).poolKey()))
                    != PoolId.unwrap(PoolIdLibrary.toId(key))
        ) revert MetaVifi.KeyMismatch(id);
    }

    function _sorted(address a, address b) private pure returns (address, address) {
        return a < b ? (a, b) : (b, a);
    }

    /// @dev Mints the currency's one full-range position, owned by the core at salt `0`, and
    /// returns the liquidity it holds and what each leg ACTUALLY cost. `registerCurrency` sizes
    /// the parked books off those last two, so they are the point of this function as much as
    /// the position is.
    /// @dev THE COST IS THE POOL'S OWN DELTA, NOT A LOCAL ESTIMATE. `modifyLiquidity` returns the
    /// caller's delta at the pool's own rounding, and the core pays exactly that, so there is no
    /// quiet way for the parked books to be sized off a number settlement did not take: an
    /// under-payment leaves a nonzero delta and v4 closes the lock `CurrencyNotSettled`.
    /// @dev The liquidity is `getLiquidityForAmounts` over the offer at the live price, so
    /// neither leg can cost more than it offers.
    function mintvpAMM(IPoolManager poolManager, PoolKey memory key, bool ftIsCurrency0, uint256 ftLeg, uint256 rtLeg)
        external
        returns (uint128 liq, uint256 paid0, uint256 paid1)
    {
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);

        (uint256 offer0, uint256 offer1) = ftIsCurrency0 ? (ftLeg, rtLeg) : (rtLeg, ftLeg);
        liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);

        (paid0, paid1) = _add(poolManager, key, liq);
    }

    /// @dev The balanced push of canon's P7: tops the core's position up with the largest slice
    /// `(rIn, fIn)` affords at the live price, and returns what each leg actually cost. `addDepth`
    /// debits the parked books by those two numbers, so they are the point of this function as
    /// much as the liquidity is.
    /// @dev THE SAME POSITION, NEVER A SECOND ONE. The core's position is keyed by
    /// `(owner, range, salt)`, and all three are fixed (the core, full range, `0`), so a top-up
    /// lands in the position `mintvpAMM` opened, and every mark sees it: `_marks`, `_reserves` and
    /// `navLP`.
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
    /// does not revert and never opens a pool". `registerCurrency`'s `NoLiquidityMinted` is the
    /// opposite rule for the opposite call — a genesis that deployed nothing is a failure,
    /// a top-up that could not afford a unit of liquidity is not.
    /// @dev THE DELTA PAID IS PRINCIPAL ALONE BECAUSE NO FEE CAN ACCRUE TO THE POSITION. The factory
    /// refuses a nonzero vpAMM fee, and the vpAMM door refuses every donation (D108), so the
    /// position's fee growth never moves and `callerDelta` carries no fees.
    function pushvpAMM(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rIn, uint256 fIn)
        external
        returns (uint256 rPaid, uint256 fPaid)
    {
        PoolKey memory key = c.vpammKey;
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);

        (uint256 offer0, uint256 offer1) = c.ftIsCurrency0 ? (fIn, rIn) : (rIn, fIn);
        uint128 liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);
        if (liq == 0) return (0, 0);

        (uint256 paid0, uint256 paid1) = _add(poolManager, key, liq);
        (fPaid, rPaid) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
    }

    /// @dev The external door onto the balanced pull, for `MetaVifi.terminate`. `_removeDepth`
    /// above reaches the same body through the private form, which keeps P8's own pull an internal
    /// jump rather than a second `DELEGATECALL`.
    function pullvpAMM(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rWanted)
        external
        returns (uint256 rGot, uint256 fGot)
    {
        return _pullvpAMM(poolManager, c, rWanted);
    }

    /// @dev The balanced pull of canon's P8, the exact mirror of `pushvpAMM`: takes the
    /// slice of the position worth `rWanted` redemption tokens back into this contract, and
    /// returns what BOTH legs actually delivered.
    /// @dev THE LIQUIDITY IS DERIVED FROM THE R LEG ALONE, not from a pair of offers. P8's
    /// quantity is `Delta_R`; the fiat leg is whatever `rho` makes it, which is the definition
    /// of a balanced slice. `getLiquidityForAmount0`/`1` are the exact inverses of the amount the
    /// pool pays back, so the round trip loses at most the one wei the floor discards.
    /// @dev IT DELIVERS AT MOST `rWanted`, NEVER MORE, AND TAKES EXACTLY THE CREDIT. v4 rounds a
    /// removal DOWN, so the caller must exercise what came back rather than what it asked for.
    /// That favours the protocol, and the residue stays in the pool where it was already
    /// protocol-owned. The takes are the pool's own positive delta, so the lock closes flat.
    /// @dev "AT MOST `rWanted`" RESTS ON THE DELTA BEING PRINCIPAL ALONE: the vpAMM fee is 0 and
    /// the vpAMM door refuses every donation (D108), so no fee can reach this delta.
    function _pullvpAMM(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rWanted)
        private
        returns (uint256 rGot, uint256 fGot)
    {
        PoolKey memory key = c.vpammKey;
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);

        // R is currency1 exactly when FT is currency0, so the leg that prices it is
        // `amount1` over `[sqrtLower, sqrtPrice]` and otherwise `amount0` over
        // `[sqrtPrice, sqrtUpper]` -- the two halves `getAmountsForLiquidity` reads back.
        uint128 liq = c.ftIsCurrency0
            ? LiquidityAmounts.getLiquidityForAmount1(sqrtLower, sqrtPriceX96, rWanted)
            : LiquidityAmounts.getLiquidityForAmount0(sqrtPriceX96, sqrtUpper, rWanted);
        if (liq == 0) return (0, 0);

        BalanceDelta delta = _modify(poolManager, key, -int256(uint256(liq)));
        uint256 got0 = uint256(uint128(delta.amount0()));
        uint256 got1 = uint256(uint128(delta.amount1()));
        _take(poolManager, key.currency0, got0);
        _take(poolManager, key.currency1, got1);

        (fGot, rGot) = c.ftIsCurrency0 ? (got0, got1) : (got1, got0);
    }

    /// @dev Adds `liq` to the core's position and pays the pool exactly what it charged.
    function _add(IPoolManager poolManager, PoolKey memory key, uint128 liq)
        private
        returns (uint256 paid0, uint256 paid1)
    {
        BalanceDelta delta = _modify(poolManager, key, int256(uint256(liq)));
        paid0 = uint256(uint128(-delta.amount0()));
        paid1 = uint256(uint128(-delta.amount1()));
        _pay(poolManager, key.currency0, paid0);
        _pay(poolManager, key.currency1, paid1);
    }

    /// @dev The core's full-range position at salt `0` (D109), moved by `liquidityDelta`.
    /// `callerDelta` is principal plus any fees the position accrued. Fees stay zero because the
    /// vpAMM fee is 0 and the vpAMM door refuses every donation (D108).
    function _modify(IPoolManager poolManager, PoolKey memory key, int256 liquidityDelta)
        private
        returns (BalanceDelta delta)
    {
        (int24 lower, int24 upper) = CoreLib.fullRange(key.tickSpacing);
        (delta,) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: lower, tickUpper: upper, liquidityDelta: liquidityDelta, salt: bytes32(0)
            }),
            ""
        );
    }

    /// @dev Settles one owed leg with v4's ERC-20 payment sequence: sync, transfer, settle.
    function _pay(IPoolManager poolManager, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }

    /// @dev Takes one credited leg back into the core.
    function _take(IPoolManager poolManager, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        poolManager.take(leg, address(this), amount);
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
        bytes32 id,
        uint256 rOut
    ) external returns (uint256 rExercised, uint256 usdcToHub) {
        return _removeDepth(currencies, poolManager, id, rOut);
    }

    /// @dev `MetaVifi.residualDepth`'s body, `CoreLib.residualDepth`, reached from here so the core
    /// carries no inlined copy of it (EIP-170).
    function residualDepth(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id
    ) external view returns (uint256) {
        return CoreLib.residualDepth(currencies, poolManager, id);
    }

    /// @dev `MetaVifi.liquidCapacity`'s body, the effective P8 gauge `z* + r*` (`core-maths.md:774`),
    /// moved here beside the passage it sizes so `MetaVifi` fits under EIP-170. Its reasoning is on
    /// `MetaVifi.liquidCapacity`, where a reader meets it.
    function liquidCapacity(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id
    ) external view returns (uint256) {
        MetaVifi.Currency storage c = CoreLib.currency(currencies, id);
        if (c.terminated) return 0;

        uint256 rate = CoreLib.pR(c);
        uint256 zStar = Math.min(c.zR, Math.mulDiv(c.zF, 1e18, rate)); // min(Z_R, Z_F/P_R)
        uint256 sRes = CoreLib.residualDepth(currencies, poolManager, id); // S^res_R, Definition 8 (`:379`)
        uint256 poolRate = CoreLib.rho(poolManager, c);

        uint256 rStar;
        if (rate > poolRate) {
            // `Z_F - z* P_R` cannot underflow: both arms of the `min` above satisfy
            // `z* <= Z_F/P_R`, and flooring `z* P_R` back only moves it further under `Z_F`.
            uint256 budget = c.zF - Math.mulDiv(zStar, rate, 1e18);
            rStar = Math.min(sRes, Math.mulDiv(budget, 1e18, rate - poolRate));
        } else {
            rStar = sRes;
        }
        return (zStar + rStar) / USDC_TO_WAD;
    }

    /// @dev P8's two legs. Private rather than the external door above so that neither leg pays a
    /// second `DELEGATECALL` to reach the balanced pull.
    function _removeDepth(
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        IPoolManager poolManager,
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
            uint256 residual = CoreLib.residualDepth(currencies, poolManager, id);
            if (fromPool > residual) revert MetaVifi.RemovalExceedsResidual(fromPool, residual);

            (uint256 rPulled, uint256 fPulled) = _pullvpAMM(poolManager, c, fromPool);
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
