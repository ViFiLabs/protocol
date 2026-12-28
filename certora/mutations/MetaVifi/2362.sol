/* ── MUTATION MetaVifi #2362 ──────────────────────────────
 * @desc:   the conversion refuses an escrow above its cap instead of one within it, so no excess ever reaches the hub.
 * @rules:  rcMvAnyCallerCanConvertExcessOverANonzeroCap
 * @conf:   certora/confs/MetaVifi/MetaVifi_access_and_reach/reachability_convert_excess_headroom_any_caller.conf
 * @target: src/lib/AirlockLib.sol
 * Was:     (convertExcessHeadroom, :355) if (c.sU <= retained) revert Errors.Core__HeadroomWithinCap(CoreLib.rr(c), rrMax);
 * Now:     if (c.sU > retained) revert Errors.Core__HeadroomWithinCap(CoreLib.rr(c), rrMax);
 * ────────────────────────────────────────────────────────────────────*/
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
import {GenesisMath} from "src/math/GenesisMath.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MetaVifi, USDC_TO_WAD, IssAMMHook} from "src/MetaVifi.sol";
import {IRegistry} from "src/interfaces/core/IRegistry.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev Fiat wei liquidCapacity holds back from the parked-fiat budget: one for the exercise's single
/// floored fiat burn taking a wei more than its two floored legs, one for the pull's fiat leg flooring.
/// The position's redemption leg is also read floored, which liquidCapacity allows for separately as the
/// fiat one redemption-token wei costs, rounded up
uint256 constant CAPACITY_BUDGET_HOLDBACK = 2;

/// @dev The most live currencies the registry holds at once. Sized so that one forced close of every live currency
/// fits one transaction with honest venues. A terminated currency frees its place and keeps its registry entry
uint256 constant MAX_LIVE_CURRENCIES = 8;

/// @notice The core's airlock: moves dollars between the float, each currency's hub and its headroom, and
/// adds and removes the core's vpAMM liquidity. Run by delegatecall from MetaVifi
/// @dev External library functions, so their code stays out of MetaVifi, which sits near the contract size
/// limit. Immutables arrive as arguments, since a delegatecalled library cannot read the caller's bytecode
/// @dev The float, aU, cannot be a storage pointer, so every function that moves it takes it by value and
/// returns the new figure for MetaVifi to write back. A dropped return compiles and silently stops moving
/// money
/// @dev The vpAMM functions run inside the caller's open lock, where address(this) is the core, and settle
/// the core's deltas before returning. The core owns one full-range position at salt 0. The vpAMM charges no
/// fee and its hook refuses every donation, so each delta settled is principal alone
library AirlockLib {
    using SafeERC20 for IERC20;

    /// @dev The plain values of registerCurrency, bundled into one struct so the entry point stays within the
    /// stack limit of its calldata decoder. MetaVifi.registerCurrency builds it
    struct RegisterParams {
        bytes32 id;
        address usdc;
        uint256 thetaMin;
        uint256 thetaMinFloor;
        uint256 thetaMinCeiling;
        uint256 aU;
        uint256 max;
    }

    /// @dev MetaVifi.registerCurrency's genesis, after the core has computed the ceiling: refuses a known id and a
    /// registry that already holds MAX_LIVE_CURRENCIES live entries, checks the theta floor against its bounds,
    /// records the floor, debits the float, mints both legs, opens the vpAMM position, publishes the entry and
    /// emits CurrencyRegistered. p.max is the lower of MetaVifi.maxDraw and MetaVifi.deployableFloat, which the
    /// caller computes. Returns the new float for the caller to write back
    function registerCurrency(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(bytes32 => uint256) storage thetaMinOf,
        IPoolManager poolManager,
        RegisterParams memory p,
        DataTypes.Currency memory c,
        GenesisMath.Genesis memory g
    ) external returns (uint256 newAU) {
        // The inverse of CoreLib.currency(id): re-registering would orphan the first entry's pools and list
        // id twice in currencyIds, which navL() would then double-count.
        if (address(currencies[p.id].ft) != address(0)) revert Errors.Core__CurrencyExists(p.id);
        // Terminated entries stay in currencyIds for their claims, so only the live ones count against the cap.
        if (_liveCurrencies(currencies, currencyIds) >= MAX_LIVE_CURRENCIES) {
            revert Errors.Core__LiveCurrencyLimitReached(MAX_LIVE_CURRENCIES);
        }
        // The theta floor is kept outside the Currency struct, which every swap copies and none needs
        // it for. It must sit inside the configured bounds.
        if (p.thetaMin < p.thetaMinFloor || p.thetaMin > p.thetaMinCeiling) {
            revert Errors.Core__ThetaMinOutOfRange(p.thetaMin, p.thetaMinFloor, p.thetaMinCeiling);
        }
        thetaMinOf[p.id] = p.thetaMin;
        // The tokens, the vpAMM key and its token order arrive separately and money moves against all
        // of them, so _checkKeys checks them against each other. The ssAMM and VARQ hooks each bind
        // their own key, the vpAMM hook is the one the factory names, and the VARQ pool charges no fee.
        _checkKeys(p.id, c, p.usdc);
        // The pooled redemption tokens are WAD and the float is USDC 6 dp; the division rounds down
        // and the core keeps the remainder. The legs are written into the memory entry here, so the
        // checks below and the store read the same figures.
        c.sU = g.xR / USDC_TO_WAD;
        // The genesis buffer leg, booked to hU and moved to headroom once the entry is published.
        c.hU = g.cU / USDC_TO_WAD;
        {
            // Checked as one claim on the float, not two: a genesis that could fund the mint but not
            // the buffer is refused outright rather than half-executed.
            uint256 committed = c.sU + c.hU - GenesisMath.issuerUsdc(c.provision);
            if (committed > p.max) revert Errors.Core__DrawExceedsMax(committed, p.max);
            newAU = p.aU - committed;
        }

        _mintGenesis(poolManager, p.id, c, g);

        // Published in one store, after the mint, so nothing reached during the mint sees a
        // half-built entry. The ledger fields are overwritten so they stay the core's to write.
        // Open: a re-entrant registerCurrency at the same id passes Core__CurrencyExists. The caller
        // writes the float after this function returns, so it would also size its ceiling from the
        // undebited float, and the outer write would overwrite its debit; only the factory reaches it.
        // Genesis charges no fee, so both fee books start at zero. Zeroed rather than trusted: a
        // nonzero value would credit fee income nobody paid and count it into navL().
        c.qU = 0;
        c.bU = 0;
        c.bLossU = 0;
        c.sLossU = 0;
        // Likewise the termination fields, which only termination may write: an entry must not
        // arrive already closed or with a locked rate.
        c.terminated = false;
        c.lockedD = 0;
        currencies[p.id] = c;
        currencyIds.push(p.id);

        // Moves the genesis buffer from the hub into headroom, by the same path a live deploy takes.
        CoreLib.deployToHeadroom(currencies[p.id], c.hU);

        // Genesis is the first writer of zR and zF, so the location checks hold from the first
        // state the currency publishes.
        CoreLib.assertLocations(currencies[p.id]);

        emit IRegistry.CurrencyRegistered(p.id, address(c.ft), address(c.rt), p.thetaMin, p.aU - newAU);
    }

    /// @dev The registry entries that are not terminated. Reads one flag per entry and nothing else
    function _liveCurrencies(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32[] storage currencyIds)
        private
        view
        returns (uint256 live)
    {
        for (uint256 i = 0; i < currencyIds.length; i++) {
            if (!currencies[currencyIds[i]].terminated) live++;
        }
    }

    /// @dev registerCurrency's mint: mints both legs to the core, opens the vpAMM position and writes the
    /// pooled and parked books into c. Its own frame, so registerCurrency fits the coverage build's stack
    function _mintGenesis(
        IPoolManager poolManager,
        bytes32 id,
        DataTypes.Currency memory c,
        GenesisMath.Genesis memory g
    ) private {
        c.ft.mint(address(this), g.f0);
        c.rt.mint(address(this), g.xR);
        (uint128 liq, uint256 paid0, uint256 paid1) = _mintvpAMM(poolManager, c.vpammKey, c.ftIsCurrency0, g.yF, g.xR);
        // Defense in depth: v4 already rejects a zero liquidity delta on a fresh pool, but a genesis
        // must never debit the float and deploy nothing.
        if (liq == 0) revert Errors.Core__NoLiquidityMinted(id);

        // zR and zF are minted less pooled, never a balance read.
        (uint256 ftPooled, uint256 rtPooled) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
        c.xR = rtPooled; // the redemption tokens the pool actually took
        c.zR = g.xR - rtPooled;
        c.zF = g.f0 - ftPooled - g.wF;
    }

    /// @dev registerCurrency's key checks; reverts Core__KeyMismatch on any failure. The vpAMM key must pair the
    /// fiat and redemption tokens sorted, agree with ftIsCurrency0 and name the factory's vpAMM hook. The
    /// ssAMM key must pair the fiat token with rwaFiat, and the VARQ key the fiat token with USDC at fee 0,
    /// each naming a hook bound to that exact key
    /// @dev The factory's vpAMM hook is never zero, so the equality alone refuses a hookless vpAMM key
    function _checkKeys(bytes32 id, DataTypes.Currency memory c, address usdc) private view {
        (address lo, address hi) = _sorted(address(c.ft), address(c.rt));
        if (
            V4Currency.unwrap(c.vpammKey.currency0) != lo || V4Currency.unwrap(c.vpammKey.currency1) != hi
                || c.ftIsCurrency0 != (lo == address(c.ft))
                || address(c.vpammKey.hooks) != ViFiFactory(MetaVifi(address(this)).factory()).vpammHook()
        ) revert Errors.Core__KeyMismatch(id);
        _checkHookKey(id, c.ssammKey, address(c.ft), c.rwaFiat);
        if (c.varqKey.fee != 0) revert Errors.Core__KeyMismatch(id);
        _checkHookKey(id, c.varqKey, address(c.ft), usdc);
    }

    /// @dev One hooked key: a and b sorted, a hook named, and that hook bound to this key
    function _checkHookKey(bytes32 id, PoolKey memory key, address a, address b) private view {
        (address lo, address hi) = _sorted(a, b);
        address hook = address(key.hooks);
        if (
            hook == address(0) || V4Currency.unwrap(key.currency0) != lo || V4Currency.unwrap(key.currency1) != hi
                || PoolId.unwrap(PoolIdLibrary.toId(IssAMMHook(hook).poolKey()))
                    != PoolId.unwrap(PoolIdLibrary.toId(key))
        ) revert Errors.Core__KeyMismatch(id);
    }

    function _sorted(address a, address b) private pure returns (address, address) {
        return a < b ? (a, b) : (b, a);
    }

    /// @dev Opens the currency's full-range position, owned by the core at salt 0, at the live price.
    /// Returns the liquidity and what each leg cost; registerCurrency sizes the parked books from those
    /// costs. The costs are the pool's own delta, which the core pays exactly, and neither leg costs more
    /// than offered
    function _mintvpAMM(IPoolManager poolManager, PoolKey memory key, bool ftIsCurrency0, uint256 ftLeg, uint256 rtLeg)
        private
        returns (uint128 liq, uint256 paid0, uint256 paid1)
    {
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);

        (uint256 offer0, uint256 offer1) = ftIsCurrency0 ? (ftLeg, rtLeg) : (rtLeg, ftLeg);
        liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);

        (paid0, paid1) = _add(poolManager, key, liq);
    }

    /// @dev Tops up the core's position with the largest balanced slice of rIn and fIn at the live price,
    /// and returns what each leg cost; addDepth debits the parked books by those amounts. What the slice
    /// cannot use stays parked. Adding liquidity does not move the pool price. Zero liquidity is a no-op,
    /// not a revert
    /// @dev Owner, range and salt are fixed, so this always adds to the one position _mintvpAMM opened
    function pushvpAMM(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rIn, uint256 fIn)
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
        c.xR += rPaid; // track the R the pool charged
    }

    /// @dev External entry to the balanced pull, for termination. _removeDepth uses the private form, so
    /// its pull is an internal jump rather than a second delegatecall
    function pullvpAMM(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rWanted)
        external
        returns (uint256 rGot, uint256 fGot)
    {
        return _pullvpAMM(poolManager, c, rWanted);
    }

    /// @dev Removes the slice of the core's position worth rWanted redemption tokens, balanced at the live
    /// price, and takes both legs to the core. Returns what each leg delivered. v4 rounds a removal down,
    /// so it can deliver less than rWanted but never more, and callers must act on the returned amounts
    function _pullvpAMM(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rWanted)
        private
        returns (uint256 rGot, uint256 fGot)
    {
        PoolKey memory key = c.vpammKey;
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);

        // The liquidity comes from the R leg alone; the fiat leg is whatever the price makes it.
        // R is currency1 exactly when FT is currency0.
        uint128 liq = c.ftIsCurrency0
            ? LiquidityAmounts.getLiquidityForAmount1(sqrtLower, sqrtPriceX96, rWanted)
            : LiquidityAmounts.getLiquidityForAmount0(sqrtPriceX96, sqrtUpper, rWanted);
        if (liq == 0) return (0, 0);

        BalanceDelta delta = _modify(poolManager, key, -int256(uint256(liq)));
        // forge-lint: disable-next-line(unsafe-typecast) , a negative liquidityDelta is a removal, so PoolManager returns both legs owed TO the caller (positive), by its own documented BalanceDelta convention
        uint256 got0 = uint256(uint128(delta.amount0()));
        // forge-lint: disable-next-line(unsafe-typecast) , a negative liquidityDelta is a removal, so PoolManager returns both legs owed TO the caller (positive), by its own documented BalanceDelta convention
        uint256 got1 = uint256(uint128(delta.amount1()));
        _take(poolManager, key.currency0, got0);
        _take(poolManager, key.currency1, got1);

        (fGot, rGot) = c.ftIsCurrency0 ? (got0, got1) : (got1, got0);
        c.xR -= rGot; // track the R the pool credited
    }

    /// @dev Adds liq to the core's position and pays the pool exactly what it charged
    function _add(IPoolManager poolManager, PoolKey memory key, uint128 liq)
        private
        returns (uint256 paid0, uint256 paid1)
    {
        BalanceDelta delta = _modify(poolManager, key, int256(uint256(liq)));
        // forge-lint: disable-next-line(unsafe-typecast) , a positive liquidityDelta is an add, so PoolManager returns both legs owed BY the caller (negative); negating makes them positive, by its own documented BalanceDelta convention
        paid0 = uint256(uint128(-delta.amount0()));
        // forge-lint: disable-next-line(unsafe-typecast) , a positive liquidityDelta is an add, so PoolManager returns both legs owed BY the caller (negative); negating makes them positive, by its own documented BalanceDelta convention
        paid1 = uint256(uint128(-delta.amount1()));
        _pay(poolManager, key.currency0, paid0);
        _pay(poolManager, key.currency1, paid1);
    }

    /// @dev Moves the core's full-range position at salt 0 by liquidityDelta. The delta carries no fees,
    /// since the vpAMM charges none and its hook refuses donations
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

    /// @dev Settles one owed leg: sync, transfer, settle
    function _pay(IPoolManager poolManager, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }

    /// @dev Takes one credited leg back into the core
    function _take(IPoolManager poolManager, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        poolManager.take(leg, address(this), amount);
    }

    /// @dev Moves amount of the float into the currency's hub, at most deployable, which the caller
    /// computes as MetaVifi.deployableFloat. Returns the new float for the caller to write back
    function pushToHub(DataTypes.Currency storage c, uint256 aU, uint256 deployable, uint256 amount)
        external
        returns (uint256 newAU)
    {
        // The bound is the deployable float, not the float: without it the hub could take dollars
        // the vault already owes redeemers, or drop the float under its buffer floor.
        uint256 max = deployable;
        if (amount > max) revert Errors.Core__DrawExceedsMax(amount, max);

        newAU = aU - amount;
        c.hU += amount;
    }

    /// @dev Moves amount of the currency's hub back to the float and returns the new float. Bounded by
    /// this currency's hub alone, so one currency's committed dollars cannot leave against another's
    function pullFromHub(DataTypes.Currency storage c, uint256 aU, uint256 amount) external returns (uint256 newAU) {
        if (amount > c.hU) revert Errors.Core__PullExceedsHub(amount, c.hU);

        c.hU -= amount;
        newAU = aU + amount;
    }

    /// @dev Moves d of the hub into the escrow, which raises the headroom by d. Reverts above the hub
    /// balance
    function deployHubToHeadroom(DataTypes.Currency storage c, uint256 d) external {
        if (d > c.hU) revert Errors.Core__PullExceedsHub(d, c.hU);

        CoreLib.deployToHeadroom(c, d);
    }

    /// @dev Moves the escrow above rrMax times the redemption supply back to the hub and returns the
    /// amount moved. The amount kept rounds up, so the headroom left is at or above the cap. Reverts
    /// with Core__HeadroomWithinCap when there is no excess
    function convertExcessHeadroom(DataTypes.Currency storage c, uint256 rrMax) external returns (uint256 e) {
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        uint256 retained = Math.mulDiv(rrMax, sR, 1e18, Math.Rounding.Ceil); // the escrow the cap keeps
        if (c.sU > retained) revert Errors.Core__HeadroomWithinCap(CoreLib.rr(c), rrMax); // MUTATION: the within-cap test inverted

        e = c.sU - retained; // the excess over the cap
        c.sU -= e;
        c.hU += e;
    }

    /// @dev Exercises rOut redemption tokens for hub dollars: from the parked books first, then a
    /// balanced pull from the vpAMM for the rest. Shared by MetaVifi.removeDepth and realizeForLoss, so
    /// the two cannot drift apart
    /// @dev No gate of its own: MetaVifi.removeDepth carries the termination gate, and
    /// realizeForLoss never reaches a terminated currency, whose liquidCapacity is zero
    function removeDepth(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        uint256 rOut
    ) external returns (uint256 rExercised, uint256 usdcToHub) {
        return _removeDepth(currencies, poolManager, id, rOut);
    }

    /// @dev The redemption tokens one full exit of id would exercise, WAD, at the pool's live price. Reached
    /// from here so the core carries no inlined copy of the exit solver: MetaVifi.removeDepth reads it before
    /// and after the removal to bound how far a depth call may cut the exit
    function fullExitR(mapping(bytes32 => DataTypes.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        external
        view
        returns (uint256)
    {
        return CoreLib.fullExitR(currencies, poolManager, id);
    }

    /// @dev The body of MetaVifi.residualDepth, reached from here so the core carries no inlined copy
    function residualDepth(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id
    ) external view returns (uint256) {
        return CoreLib.residualDepth(currencies, poolManager, id);
    }

    /// @dev What the parked books can exercise plus what removeDepth can still pull from the pool and
    /// exercise, in USDC 6 dp, rounded down. Zero once terminated
    function liquidCapacity(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id
    ) external view returns (uint256) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        if (c.terminated) return 0;

        uint256 sRes = CoreLib.residualDepth(currencies, poolManager, id); // what the pool may still give up
        // A balanced pull returns the position's own fiat per redemption token, not the spot price: the
        // spot price reads high when FT is currency0, and the budget arm amplifies that.
        (uint256 xR, uint256 yF) = CoreLib.reserves(poolManager, c);
        return capacityOf(c.zR, c.zF, CoreLib.pR(c), sRes, xR, yF);
    }

    /// @dev The arithmetic of liquidCapacity, USDC 6 dp, rounded down. zR and zF are the parked books, rate
    /// is the protocol rate, sRes what the pool may still give up, and xR and yF the position's own legs.
    /// The ratio stays a fraction, so no division rounds the rate before the budget is divided by it
    function capacityOf(uint256 zR, uint256 zF, uint256 rate, uint256 sRes, uint256 xR, uint256 yF)
        internal
        pure
        returns (uint256)
    {
        uint256 zStar = Math.min(zR, Math.mulDiv(zF, 1e18, rate)); // what the parked books can exercise
        uint256 pullFiat = Math.mulDiv(rate, xR, 1e18, Math.Rounding.Ceil); // the fiat exercising xR needs

        // Cannot underflow: zStar never needs more than the parked fiat to exercise.
        uint256 budget = zF - Math.mulDiv(zStar, rate, 1e18);

        // The fiat one redemption-token wei costs, rounded up. The position's legs are read rounded down, so a
        // pull can fall this far short of the fiat its own exercise needs, besides the 2-wei holdback.
        uint256 q = Math.ceilDiv(rate, 1e18);
        uint256 rStar;
        if (pullFiat + q > yF) {
            budget = budget > CAPACITY_BUDGET_HOLDBACK ? budget - CAPACITY_BUDGET_HOLDBACK : 0;
            rStar = Math.min(sRes, Math.mulDiv(budget, xR, pullFiat + q - yF));
        } else if (xR > 0 && Math.mulDiv(yF - pullFiat - q, sRes, xR) + budget >= CAPACITY_BUDGET_HOLDBACK) {
            // The share of the pull's surplus fiat that sRes draws, less the wei above, and the spare parked fiat
            // cover the holdback. Without them none of the pool leg is taken, since the exercise could fall short.
            rStar = sRes;
        }
        return (zStar + rStar) / USDC_TO_WAD;
    }

    /// @dev The body of removeDepth. Private, so the balanced pull is an internal jump rather than a
    /// second delegatecall
    function _removeDepth(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        uint256 rOut
    ) private returns (uint256 rExercised, uint256 usdcToHub) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        // The supply ratio, read before anything moves. The balanced pull below does not change
        // supply, so it still holds afterwards.
        uint256 rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());

        // Match liquidCapacity's parked leg: the parked fiat can exercise fewer than zR redemption
        // tokens, so the rest comes from the pool.
        uint256 fromParked = Math.min(rOut, Math.min(c.zR, Math.mulDiv(c.zF, 1e18, rate)));
        rExercised = fromParked;

        // === LEG 1: the balanced pull, only for what the parked books cannot cover.
        uint256 fromPool = rOut - fromParked;
        if (fromPool > 0) {
            uint256 residual = CoreLib.residualDepth(currencies, poolManager, id);
            if (fromPool > residual) revert Errors.Core__RemovalExceedsResidual(fromPool, residual);

            (uint256 rPulled, uint256 fPulled) = _pullvpAMM(poolManager, c, fromPool);
            c.zR += rPulled;
            c.zF += fPulled;
            rExercised = fromParked + rPulled;
        }

        // === LEG 2: exercise from the parked books.
        uint256 requiredF = Math.mulDiv(rExercised, rate, 1e18); // the fiat the exercise burns
        // Checked after the pull, which is what tops up the parked fiat. A revert unwinds the pull
        // with it.
        if (requiredF > c.zF) revert Errors.Core__ParkedFiatShortfall(requiredF, c.zF);

        usdcToHub = rExercised / USDC_TO_WAD;
        c.zR -= rExercised;
        c.zF -= requiredF;
        c.sU -= usdcToHub;
        c.hU += usdcToHub;
        CoreLib.burn(c, requiredF, rExercised);

        // FRE-PI's P step.
        CoreLib.assertLocations(c);
    }
}
