/* ── MUTATION MetaVifi #2362 ──────────────────────────────
 * @desc:   the conversion refuses an escrow above its cap instead of one within it, so no excess ever reaches the hub.
 * @rules:  rcMvAnyCallerCanConvertExcessOverANonzeroCap
 * @conf:   certora/confs/MetaVifi/MetaVifi_access_and_reach/reachability_convert_excess_headroom_any_caller.conf
 * @target: src/lib/AirlockLib.sol
 * Was:     (convertExcessHeadroom, :327) if (c.sU <= retained) revert Errors.Core__HeadroomWithinCap(CoreLib.rr(c), rrMax);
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
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MetaVifi, USDC_TO_WAD, IssAMMHook} from "src/MetaVifi.sol";
import {IRegistry} from "src/interfaces/core/IRegistry.sol";
import {DEPTH_NAV_CAP_BPS, DEPTH_EXIT_CAP_BPS, DEPTH_FEE_FLOOR_MULTIPLE} from "src/interfaces/core/IDepth.sol";
import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev Fiat wei liquidCapacity holds back from the parked-fiat budget: one for the exercise's single
/// floored fiat burn taking a wei more than its two floored legs, one for the pull's fiat leg flooring.
/// The pull's redemption leg is exact. liquidCapacity keeps the fiat one redemption-token wei costs, rounded up,
/// as slack besides
uint256 constant CAPACITY_BUDGET_HOLDBACK = 2;

/// @dev The most live currencies the registry holds at once. Sized so that one forced close of every live currency
/// fits one transaction with honest venues. A terminated currency frees its place and keeps its registry entry
uint256 constant MAX_LIVE_CURRENCIES = 8;

/// @notice The core's airlock: moves dollars between the float, each currency's hub and its headroom, and
/// deposits into and withdraws from the core's vpAMM reserves. Run by delegatecall from MetaVifi
/// @dev External library functions, so their code stays out of MetaVifi, which sits near the contract size
/// limit. Immutables arrive as arguments, since a delegatecalled library cannot read the caller's bytecode
/// @dev The float, aU, cannot be a storage pointer, so every function that moves it takes it by value and
/// returns the new figure for MetaVifi to write back. A dropped return compiles and silently stops moving
/// money
/// @dev The vpAMM functions run inside the caller's open lock, where address(this) is the core, and settle
/// the core's deltas before returning. The vpAMM holds the core's reserves as the hook's claims in the
/// PoolManager, and the hook's ledger is the only record of how they split between the two legs
library AirlockLib {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;

    /// @dev The basis-point denominator: 10_000 bps is 100%
    uint256 internal constant BPS = 10_000;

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

        _mintGenesis(poolManager, c, g);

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

    /// @dev registerCurrency's mint: mints both legs to the core, seeds the vpAMM with the pool's whole fiat
    /// supply and redemption mint, and writes the pooled and parked books into c. Its own frame, so
    /// registerCurrency fits the coverage build's stack
    function _mintGenesis(IPoolManager poolManager, DataTypes.Currency memory c, GenesisMath.Genesis memory g) private {
        c.ft.mint(address(this), g.f0);
        c.rt.mint(address(this), g.xR);
        (uint256 amount0, uint256 amount1) = c.ftIsCurrency0 ? (g.yF, g.xR) : (g.xR, g.yF);
        _depositvpAMM(poolManager, c.vpammKey, amount0, amount1);

        // zR and zF are minted less pooled, never a balance read. The pool takes both legs in full.
        c.xR = g.xR;
        c.zR = 0;
        c.zF = g.f0 - g.yF - g.wF;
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

    /// @dev Deposits the largest balanced slice of rIn and fIn at the pool's price, and returns what each leg
    /// cost; addDepth debits the parked books by those amounts. What the slice cannot use stays parked. Adding
    /// reserves does not move the price by more than the slice's rounding. An offer too small to price is a
    /// no-op, not a revert
    function pushvpAMM(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rIn, uint256 fIn)
        external
        returns (uint256 rPaid, uint256 fPaid)
    {
        PoolKey memory key = c.vpammKey;
        (uint256 price0, uint256 price1) = IvpAMMHook(address(key.hooks)).priceReserves(key.toId());
        (uint256 xR, uint256 yF) = c.ftIsCurrency0 ? (price1, price0) : (price0, price1);

        (rPaid, fPaid) = vpAMMMath.depositSlice(xR, yF, rIn, fIn);
        if (rPaid == 0) return (0, 0);

        (uint256 amount0, uint256 amount1) = c.ftIsCurrency0 ? (fPaid, rPaid) : (rPaid, fPaid);
        _depositvpAMM(poolManager, key, amount0, amount1);
        c.xR += rPaid; // track the R the pool took
    }

    /// @dev External entry to the balanced pull, for termination. _removeDepth uses the private form, so
    /// its pull is an internal jump rather than a second delegatecall
    function pullvpAMM(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rWanted)
        external
        returns (uint256 rGot, uint256 fGot)
    {
        return _pullvpAMM(poolManager, c, rWanted);
    }

    /// @dev Withdraws the slice of the pool's reserves worth rWanted redemption tokens, at the live ratio, and
    /// takes both legs to the core. Returns what each leg delivered. The fiat leg rounds down, so the pool keeps
    /// the residue, and callers must act on the returned amounts. Reverts with vpAMM__InsufficientReserves
    /// when rWanted is above the redemption reserve
    function _pullvpAMM(IPoolManager poolManager, DataTypes.Currency storage c, uint256 rWanted)
        private
        returns (uint256 rGot, uint256 fGot)
    {
        if (rWanted == 0) return (0, 0);
        PoolKey memory key = c.vpammKey;
        (uint256 xR, uint256 yF) = CoreLib.reserves(poolManager, c);
        (rGot, fGot) = vpAMMMath.withdrawSlice(xR, yF, rWanted);

        (uint256 amount0, uint256 amount1) = c.ftIsCurrency0 ? (fGot, rGot) : (rGot, fGot);
        IvpAMMHook(address(key.hooks)).withdraw(key, amount0, amount1);
        c.xR -= rGot; // track the R the pool gave up
    }

    /// @dev Pays both legs into the PoolManager, credits the hook with them as claims and records them in the
    /// hook's ledger. The core's deltas net to zero
    function _depositvpAMM(IPoolManager poolManager, PoolKey memory key, uint256 amount0, uint256 amount1) private {
        _fund(poolManager, address(key.hooks), key.currency0, amount0);
        _fund(poolManager, address(key.hooks), key.currency1, amount1);
        IvpAMMHook(address(key.hooks)).deposit(key, amount0, amount1);
    }

    /// @dev Settles one leg with the PoolManager and mints the hook the same amount as claims
    function _fund(IPoolManager poolManager, address hook, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        _pay(poolManager, leg, amount);
        poolManager.mint(hook, CurrencyLibrary.toId(leg), amount);
    }

    /// @dev Settles one owed leg: sync, transfer, settle
    function _pay(IPoolManager poolManager, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), amount);
        poolManager.settle();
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

    /// @dev The body of MetaVifi._chargeAllocatorDefendBudget: charges d against id's rolling defend budget,
    /// opening a new window once the last one has passed, and reverts past the cap
    function chargeDefendBudget(
        mapping(bytes32 => uint256) storage defendSpentOf,
        mapping(bytes32 => uint256) storage defendWindowStartOf,
        DataTypes.Currency storage c,
        bytes32 id,
        uint256 d,
        uint256 defendWindow,
        uint256 defendCapBps
    ) external {
        uint256 spent = defendSpentOf[id];
        if (block.timestamp >= defendWindowStartOf[id] + defendWindow) {
            defendWindowStartOf[id] = block.timestamp;
            spent = 0;
        }

        uint256 cap = ((c.sU + c.qU + c.bU + c.hU) * defendCapBps) / BPS;
        if (spent + d > cap) revert Errors.Core__DefendCapExceeded(d, spent, cap);
        defendSpentOf[id] = spent + d;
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

    /// @dev The gate before a depth call: the cooldown has passed and, where the vault has code, its entry
    /// plus exit fee meets the floor and it holds no epoch waiting to be struck
    function checkDepthWindow(uint256 depthNextAt, address vault) external view {
        if (block.timestamp < depthNextAt) revert Errors.Core__DepthCooldown(depthNextAt);
        if (vault.code.length != 0) {
            (uint16 entry, uint16 exit,,) = IVifiUSDC(vault).fees();
            uint256 total = uint256(entry) + exit;
            uint256 minimum = DEPTH_NAV_CAP_BPS * DEPTH_FEE_FLOOR_MULTIPLE;
            if (total < minimum) revert Errors.Core__DepthFeeFloor(total, minimum);
            if (IVifiUSDC(vault).eligibleUnstruckEpoch()) revert Errors.Core__DepthDuringEligibleEpoch();
        }
    }

    /// @dev Bounds how far one depth call moved the NAV at exit value, against the figure read before it
    function checkDepthNav(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        IPoolManager poolManager,
        uint256 navBefore
    ) external view {
        uint256 navAfter = WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, true);
        uint256 movement = navAfter > navBefore ? navAfter - navBefore : navBefore - navAfter;
        // The entry plus exit fee floor is larger than the most one depth call can move NAV,
        // so trading around a depth call loses money.
        uint256 cap = Math.mulDiv(navBefore, DEPTH_NAV_CAP_BPS, BPS);
        if (movement > cap) revert Errors.Core__DepthNavExceeded(movement, cap);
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
    /// the removal and hands the figure to checkExitImpact afterwards
    function fullExitR(mapping(bytes32 => DataTypes.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        external
        view
        returns (uint256)
    {
        return CoreLib.fullExitR(currencies, poolManager, id);
    }

    /// @dev Bounds how far a removal cut id's full exit, against the figure read before it. The floor rounds up
    function checkExitImpact(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        uint256 fullExitRBefore
    ) external view {
        uint256 fullExitRAfter = CoreLib.fullExitR(currencies, poolManager, id);
        uint256 minFullExitRAfter = Math.mulDiv(fullExitRBefore, BPS - DEPTH_EXIT_CAP_BPS, BPS, Math.Rounding.Ceil);
        if (fullExitRAfter < minFullExitRAfter) {
            revert Errors.Core__ExitImpactTooHigh(fullExitRBefore, fullExitRAfter);
        }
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
        // A balanced pull returns the pool's own fiat per redemption token, rounded down, not the spot price,
        // which rounds up, and the budget arm amplifies that difference.
        (uint256 xR, uint256 yF) = CoreLib.reserves(poolManager, c);
        return capacityOf(c.zR, c.zF, CoreLib.pR(c), sRes, xR, yF);
    }

    /// @dev The arithmetic of liquidCapacity, USDC 6 dp, rounded down. zR and zF are the parked books, rate
    /// is the protocol rate, sRes what the pool may still give up, and xR and yF the pool's reserves.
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

        // The fiat one redemption-token wei costs, rounded up. The pull's redemption leg is exact, so this is
        // kept as slack, besides the 2-wei holdback.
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
