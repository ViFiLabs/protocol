// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IRent} from "src/interfaces/core/IRent.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {ThetaClockLib} from "src/lib/ThetaClockLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {MetaVifi, USDC_TO_WAD, IssAMMHook} from "src/MetaVifi.sol";

/// @notice Termination and what follows it: the loss raise that can force it, the terminal unwind, holders'
/// claims, Guarantor rent, and each currency's theta and breach clock. Run by delegatecall from MetaVifi
/// @dev External library functions, so their code stays out of MetaVifi, which sits near the contract
/// size limit. Each termination door keeps its own guard on MetaVifi and reaches terminate, the effect
/// they all share, through runTermination, so it is written once
/// @dev raise, runTermination and terminate return the new float rather than writing it, since aU cannot be a
/// storage pointer. A dropped return compiles and silently strands the vault's take
library TerminationLib {
    using SafeERC20 for IERC20;
    using ThetaClockLib for DataTypes.ThetaClock;

    /// @dev Returns the rent earned by holder's ssAMM position and debits it from the Guarantors' fee
    /// share; the door pays it. The hook settles what the holder is owed; the core holds the dollars
    /// @dev Capped at the rent the book was ever owed, so a rounding gap never pays out another Guarantor's
    /// rent. After a loss writes the book down, each claim is paid the share of its rent the book still
    /// holds, and the rest of the claim leaves the written-off rent: the share stays the same for the next
    /// claim, so the order of claims changes nothing. No termination gate: termination leaves the rent
    /// out of the vault's take, so it stays claimable afterwards
    function claimRent(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 id, address holder)
        external
        returns (uint256 usdcOut)
    {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);

        uint256 claim = IssAMMHook(address(c.ssammKey.hooks)).settleRent(holder);
        uint256 owed = c.bU + c.bLossU;
        if (claim > owed) claim = owed;
        usdcOut = owed == 0 ? 0 : Math.mulDiv(claim, c.bU, owed);
        c.bLossU -= claim - usdcOut;
        c.bU -= usdcOut;

        emit IRent.RentClaimed(id, holder, usdcOut);
    }

    /// @dev Burns fiatAmount of the caller's FT and returns the USDC it is paid: the claim at lockedD, rounded
    /// down in the protocol's favour, times the share of the holders' claims custody still covers. The escrow
    /// falls by the whole claim. The door checks the currency is terminated, then funds and pays the USDC
    /// @dev The share is one while the vault's books, the positions and the rent cover the loss. Past them,
    /// every claim is paid the same share of the closed currencies' claims: paying one leaves the uncovered
    /// loss and the claims still standing in the same proportion, so the order of claims changes nothing
    /// @dev Termination leaves the escrow holding the holders' claim rounded up, so floored payouts do not
    /// outrun it; ClaimExceedsEscrow refuses one that would
    /// @dev Claimed keeps its redemption-token field and emits zero, so the event signature stays stable
    function claimFiat(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        bytes32 id,
        uint256 fiatAmount
    ) external returns (uint256 usdcOut) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);

        uint256 claim = Math.mulDiv(fiatAmount, 1e18, c.lockedD) / USDC_TO_WAD;
        if (claim > c.sU) revert MetaVifi.ClaimExceedsEscrow(claim, c.sU);

        // Read before the escrow falls, so this claim is among the claims the loss is shared over.
        (uint256 past, uint256 rent, uint256 fiat, bool live) =
            _lossPastVault(currencies, currencyIds, ayc, aycMarked, ctx);
        usdcOut = claim;
        if (past > rent) {
            // A live currency still holds position equity that stands in front of the holders, even at zero
            // liquid capacity, so the raise must close it first. Gated on the registry, not on capacity: a
            // swap can move capacity, but nothing a caller does reopens a closed currency. The tolerance is
            // the rounding the raise's pulls can leave, at most one unit per pull and two pulls per currency.
            if (live && past - rent > 2 * currencyIds.length) revert MetaVifi.ForcedRealizationRequired(past, rent);
            usdcOut = past - rent >= fiat ? 0 : Math.mulDiv(claim, fiat - (past - rent), fiat);
        }

        // Effect before the burn and the payout: the escrow retires the whole claim, and what it does not
        // pay leaves the loss with it.
        c.sU -= claim;

        c.ft.burn(msg.sender, fiatAmount);

        emit ITerminator.Claimed(id, msg.sender, fiatAmount, 0, usdcOut);
    }

    /// @dev The body of MetaVifi.theta, WAD: the ssAMM's rwaFiat reserve over the FT in circulation. Only
    /// the rwaFiat leg counts, since that is what an exiting holder swaps into, scaled by the hook's own
    /// fixed scales rather than a live decimals() read. Circulation excludes the FT the vpAMM and the
    /// parked books hold. With nothing in circulation it returns type(uint256).max, above any floor
    function theta(mapping(bytes32 => DataTypes.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        external
        view
        returns (uint256)
    {
        return _theta(CoreLib.currency(currencies, id), poolManager);
    }

    /// @notice Moves id's breach clock to now, at the theta it reads now. Called after every write that
    /// can move theta, so the clock measures each stretch below the floor
    /// @return Where the clock stands after the step; only enforceTermination acts on it
    function syncTheta(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        mapping(bytes32 => uint256) storage thetaMinOf,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        IPoolManager poolManager,
        bytes32 id,
        uint256 grace
    ) external returns (DataTypes.ThetaOutcome) {
        (DataTypes.ThetaClock memory k, bool opened) =
            _syncTheta(currencies, clocks, thetaMinOf, pausedUntilOf, poolManager, id, grace);
        if (k.breachedAt == 0) return DataTypes.ThetaOutcome.Sound;
        if (opened) return DataTypes.ThetaOutcome.Checkpointed;
        if (!k.due(block.timestamp, pausedUntilOf[id], pausedUntilOf[bytes32(0)], grace)) {
            return DataTypes.ThetaOutcome.Curing;
        }
        return DataTypes.ThetaOutcome.Closed;
    }

    /// @notice Stores a new pause deadline and updates the breach clocks that the change touches.
    /// @dev A breach clock counts the time a currency stays below its theta floor, minus the paused
    /// time. When a pause changes, each clock first adds the paused time it has earned so far. Then
    /// it counts again from now, under the new deadline.
    /// @dev A currency pause (`ccy` not zero) updates the clock of that currency. The global pause
    /// (`ccy` zero) updates the clock of every currency, because it stops all of them.
    /// @dev The global deadline has two copies: `MetaVifi.pausedUntil`, which the pause gates read, and
    /// `pausedUntilOf[0]`, which the clocks read. No currency uses key zero. This function writes
    /// `pausedUntilOf[ccy]`, so for the global pause it writes the second copy.
    /// @param until The new deadline.
    function repause(
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        bytes32[] storage ids,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        bytes32 ccy,
        uint256 until
    ) external {
        uint256 gUntil = pausedUntilOf[bytes32(0)];
        if (ccy != bytes32(0)) {
            _repause(clocks, ccy, pausedUntilOf[ccy], gUntil);
        } else {
            for (uint256 i; i < ids.length; ++i) {
                _repause(clocks, ids[i], pausedUntilOf[ids[i]], gUntil);
            }
        }
        pausedUntilOf[ccy] = until;
    }

    function _repause(mapping(bytes32 => DataTypes.ThetaClock) storage clocks, bytes32 id, uint256 cOld, uint256 gOld)
        private
    {
        DataTypes.ThetaClock memory k = clocks[id];
        if (!k.below) return;
        k.repause(block.timestamp, cOld, gOld);
        clocks[id] = k;
    }

    function _syncTheta(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        mapping(bytes32 => uint256) storage thetaMinOf,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        IPoolManager poolManager,
        bytes32 id,
        uint256 grace
    ) private returns (DataTypes.ThetaClock memory k, bool opened) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        k = clocks[id];
        if (c.terminated) {
            // The ssAMM hook syncs inside every swap on its pool. Refusing its call also refuses the swap.
            if (msg.sender == address(c.ssammKey.hooks)) revert MetaVifi.CurrencyTerminated(id);
            return (k, false);
        }

        bool below = _theta(c, poolManager) < thetaMinOf[id];
        (uint40 breachedAt, uint40 since, bool wasBelow) = (k.breachedAt, k.since, k.below);
        // The pause deadlines matter only when a stretch below the floor starts or ends.
        bool flips = below != wasBelow;
        opened =
            k.step(below, block.timestamp, flips ? pausedUntilOf[id] : 0, flips ? pausedUntilOf[bytes32(0)] : 0, grace);
        if (k.breachedAt != breachedAt || k.since != since || k.below != wasBelow) clocks[id] = k;
    }

    function _theta(DataTypes.Currency storage c, IPoolManager poolManager) private view returns (uint256) {
        (, uint256 yF) = CoreLib.reserves(poolManager, c);
        uint256 wF = c.ft.totalSupply() - yF - c.zF;
        if (wF == 0) return type(uint256).max;

        IssAMMHook hook = IssAMMHook(address(c.ssammKey.hooks));
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        bool ftIsCurrency0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);

        return Math.mulDiv(ftIsCurrency0 ? r1 * s1 : r0 * s0, 1e18, wF);
    }

    /// @dev MetaVifi._raise's body: pulls depth from the live currencies to cover the loss past the vault's
    /// books, writes their hubs down by what it raised, and terminates currencies only when the loss passes
    /// their equity. Returns what was raised, what was not, and the new float for the caller to write back
    /// @dev Unlike MetaVifi._realizationNeed, zero liquid capacity does not revert here: the loss stays
    /// pending, or the forced termination below closes a currency once the loss passes the equity
    /// @dev Once a close was due, what the positions cannot cover then writes the Guarantors' rent down.
    /// unmet is what is left past the rent and every holder's claim too; with no close due it is what the
    /// pools could not raise
    function raise(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx
    ) external returns (uint256 realized, uint256 unmet, uint256 newAU) {
        uint256 residual;
        bool closeDue;
        // Scoped so the coverage build, which compiles without via_ir, keeps the closing loop's call in reach.
        {
            uint256 vaultClaim;
            (residual, vaultClaim) = _impairmentResidual(currencies, currencyIds, ayc, aycMarked, ctx);
            if (residual <= vaultClaim) revert MetaVifi.ForcedRealizationNotRequired(residual, vaultClaim);
            uint256 need = residual - vaultClaim;
            uint256 total = _liquidCapacityTotal(currencies, currencyIds, ctx.poolManager);
            // The close decision is taken before the pulls, which thin the pools and lower the exit value of the
            // circulating fiat: a currency closes only when the loss passes the unreserved float plus the live
            // currencies' exit-value equity. While the oracle rate equals the protocol rate, a VARQ trade moves that
            // sum by the fee it pays and nothing else; with the two apart, the first expansion moves it by more
            closeDue = residual > _freeFloat(ctx) + WaterfallLib.exitEquity(currencies, currencyIds, ctx.poolManager);

            unmet = _pullDepth(currencies, currencyIds, ctx.poolManager, need, total);
            realized = need - unmet;
            // Write the hubs down by what was raised, spread over the live currencies in proportion to
            // their escrow. The pulls above only moved dollars into the hubs.
            WaterfallLib.absorbStage(currencies, currencyIds, realized, MetaVifi.VaultStage.HubUsd);
            // Lower the marks of the venues still carrying losses.
            AycLib.lowerWatermarksForRaise(ayc, aycMarked, realized);
        }

        // Close what the equity cannot cover; a loss it covers but the pool could not raise stays pending, and
        // cuts nobody. After the write-down, so the pulls above are not disturbed
        if (closeDue) {
            _forceTerminations(currencies, currencyIds, ayc, aycMarked, ctx);
            // After the closes, so the vault's take is in the float and counts in front of the rent.
            unmet = _writeDownRent(currencies, currencyIds, ayc, aycMarked, ctx);
        }
        emit IRealizer.Realized(residual, realized, unmet);
        newAU = ctx.aU;
    }

    /// @dev Writes the Guarantors' rent down by the loss past the vault's books and every position, in
    /// proportion to each currency's rent, terminated ones included, and lowers the venue marks by the same.
    /// Returns what neither the rent nor the holders' claims can absorb, USDC 6 dp
    function _writeDownRent(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx
    ) private returns (uint256 unmet) {
        // _pullDepth and _forceTerminations already ran in this same raise: past the rounding of the pulls,
        // a loss left here means every currency has closed.
        (uint256 past, uint256 rent, uint256 fiat,) = _lossPastVault(currencies, currencyIds, ayc, aycMarked, ctx);
        uint256 cut = Math.min(past, rent);
        uint256 remaining = cut;
        // Shares round up, so one pass takes the whole cut: no share can exceed its own rent while the cut
        // is at most the total, and the last currencies give up the rounding.
        for (uint256 i = 0; i < currencyIds.length && remaining > 0; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            uint256 take = Math.min(Math.mulDiv(cut, c.bU, rent, Math.Rounding.Ceil), remaining);
            if (take == 0) continue;
            c.bU -= take;
            c.bLossU += take;
            remaining -= take;
            emit IRealizer.RentWrittenDown(currencyIds[i], take);
        }
        AycLib.lowerWatermarksForRaise(ayc, aycMarked, cut);
        unmet = past - cut > fiat ? past - cut - fiat : 0;
    }

    /// @dev The loss past the vault's books, then what stands behind it in order: the Guarantors' rent and the
    /// fiat claims, all USDC 6 dp, and whether any currency is still live. The fiat claims are the closed
    /// currencies' escrow, which termination left holding exactly the holders' claim. A live currency's
    /// holders are not among them: its position equity stands in front of every holder until the raise
    /// closes it. Reads every venue
    function _lossPastVault(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx
    ) private view returns (uint256 past, uint256 rent, uint256 fiat, bool live) {
        (uint256 residual, uint256 vaultClaim) = _impairmentResidual(currencies, currencyIds, ayc, aycMarked, ctx);
        if (residual <= vaultClaim) return (0, 0, 0, false);
        past = residual - vaultClaim;
        for (uint256 i = 0; i < currencyIds.length; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            rent += c.bU;
            if (c.terminated) fiat += c.sU;
            else live = true;
        }
    }

    /// @dev MetaVifi._runTermination's body: marks the ledger, then closes id through terminate at the rate
    /// locked now. Returns the vault's take and the new float, which the caller must write back
    function runTermination(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        bytes32 id
    ) public returns (uint256 vaultTake, uint256 newAU) {
        // Final mark before closing. The unabsorbed shortfall is dropped on purpose: escalating
        // here would re-enter the raise that may be closing this currency. It stays readable as
        // maxDraw() < aU. Only the unreserved float absorbs a loss, as in MetaVifi._markLedger.
        (, uint256 free,) = WaterfallLib.markYield(
            currencies, currencyIds, aycMarked, ctx.aU - ctx.aResU, ctx.tU + ctx.aResU, ctx.usdc, ayc
        );
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        (vaultTake, newAU) =
            terminate(ctx.poolManager, c, id, free + ctx.aResU, CoreLib.pR(c) + CoreLib.rho(ctx.poolManager, c));
    }

    /// @dev Pass 0 asks each currency for its pro-rata share of need, capped at its capacity; pass 1 sweeps
    /// what the caps and floors left behind, in registration order. total is the liquid capacity summed over the
    /// registry. Returns what neither pass placed
    function _pullDepth(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        IPoolManager poolManager,
        uint256 need,
        uint256 total
    ) private returns (uint256 remaining) {
        uint256 n = currencyIds.length;
        remaining = need;
        // total == 0 skips both passes: there is nothing to apportion, and pass 0 would divide by zero.
        for (uint256 pass = 0; pass < 2 && total != 0; pass++) {
            for (uint256 i = 0; i < n && remaining > 0; i++) {
                bytes32 id = currencyIds[i];
                uint256 capacity = AirlockLib.liquidCapacity(currencies, poolManager, id);
                // The same split MetaVifi.realizationShare reports.
                uint256 want = pass == 0 ? Math.mulDiv(need, capacity, total) : remaining;
                if (want > capacity) want = capacity;
                if (want > remaining) want = remaining;
                if (want == 0) continue;

                // liquidCapacity is in USDC 6 dp at par, so scaling by USDC_TO_WAD gives redemption
                // tokens. A terminated currency has zero capacity, so it never gets here.
                (, uint256 raised) = AirlockLib.removeDepth(currencies, poolManager, id, want * USDC_TO_WAD);
                remaining -= raised;
            }
        }
    }

    /// @dev Runs _forceTermination over every registered currency, in registration order. raise calls it only
    /// when the loss passed the equity
    function _forceTerminations(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx
    ) private {
        for (uint256 i = 0; i < currencyIds.length; i++) {
            _forceTermination(currencies, currencyIds, ayc, aycMarked, ctx, currencyIds[i]);
        }
    }

    /// @dev Terminates id while a loss past the vault's books is still open, and writes the new float into ctx
    /// @dev Skips rather than reverts, since one revert would unwind the raise for every currency. It reads
    /// the impairment residual, not MetaVifi._realizationNeed, whose reverts fire in exactly the states this
    /// runs in
    function _forceTermination(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        bytes32 id
    ) private {
        if (currencies[id].terminated) return;

        (uint256 residual, uint256 vaultClaim) = _impairmentResidual(currencies, currencyIds, ayc, aycMarked, ctx);
        if (residual <= vaultClaim) return;

        (, ctx.aU) = runTermination(currencies, currencyIds, ayc, aycMarked, ctx, id);
    }

    /// @dev MetaVifi._impairmentResidual over ctx's float books: the unbooked loss and the vault claim in
    /// front of it, USDC 6 dp
    function _impairmentResidual(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx
    ) private view returns (uint256 residual, uint256 vaultClaim) {
        return WaterfallLib.impairmentResidual(
            currencies, currencyIds, ctx.aU - ctx.aResU, ctx.tU + ctx.aResU, ctx.usdc, ayc, aycMarked
        );
    }

    /// @dev MetaVifi._freeFloat over ctx's float books: the float that no reservation holds, USDC 6 dp
    function _freeFloat(DataTypes.CoreContext memory ctx) private pure returns (uint256) {
        return ctx.aU > ctx.aResU ? ctx.aU - ctx.aResU : 0;
    }

    /// @dev MetaVifi.liquidCapacityTotal: the liquid capacity summed over the registry, USDC 6 dp
    function _liquidCapacityTotal(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        IPoolManager poolManager
    ) private view returns (uint256 total) {
        for (uint256 i = 0; i < currencyIds.length; i++) {
            total += AirlockLib.liquidCapacity(currencies, poolManager, currencyIds[i]);
        }
    }

    /// @dev terminate's working values, kept in memory to stay inside the stack limit of the
    /// unoptimized coverage build
    struct WindDownLocals {
        uint256 xR;
        uint256 yF;
        uint256 wF;
        uint256 rate;
        uint256 rGot;
        uint256 fGot;
        uint256 exercisable;
        uint256 rExercised;
        uint256 requiredF;
        uint256 usdcToHub;
        uint256 userClaim;
        uint256 release;
    }

    /// @dev The effect every termination door shares: locks the rate at lockedD, pulls the whole vpAMM
    /// position, exercises what the parked books can, cancels the rest of them, and leaves the escrow
    /// holding the holders' claim. The vault's fee share, the hub and the escrow above the claim go to
    /// the float. Returns the vault's take and the new float, which the caller must write back
    /// @dev lockedD is computed once by the caller before anything moves, so every step uses the same rate
    function terminate(IPoolManager poolManager, DataTypes.Currency storage c, bytes32 id, uint256 aU, uint256 lockedD)
        public
        returns (uint256 vaultTake, uint256 newAU)
    {
        // === Snapshots, before the unwind. wF must be read here, since the unwind empties the pool
        // and parked FT it excludes. The rate is read once so both legs below use the same value.
        WindDownLocals memory s;
        (s.xR, s.yF) = CoreLib.reserves(poolManager, c);
        s.wF = c.ft.totalSupply() - s.yF - c.zF; // supply less the pool's and the parked FT
        // The supply ratio. The balanced pull below does not change supply, so it still holds afterwards.
        s.rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        c.lockedD = lockedD;
        c.terminated = true;

        // === LEG 1: pull the whole position, balanced at the live price.
        (s.rGot, s.fGot) = AirlockLib.pullvpAMM(poolManager, c, s.xR);
        c.zR += s.rGot;
        c.zF += s.fGot;

        // === LEG 2: exercise from the parked books, bounded by both the parked FT and the parked
        // redemption tokens; either can bind.
        s.exercisable = Math.mulDiv(c.zF, 1e18, s.rate); // what the parked FT can exercise
        s.rExercised = s.exercisable < c.zR ? s.exercisable : c.zR;
        s.requiredF = Math.mulDiv(s.rExercised, s.rate, 1e18); // at most the parked FT
        s.usdcToHub = s.rExercised / USDC_TO_WAD;
        c.zR -= s.rExercised;
        c.zF -= s.requiredF;
        c.sU -= s.usdcToHub;
        c.hU += s.usdcToHub;
        CoreLib.burn(c, s.requiredF, s.rExercised);

        // Checked before the cancellation zeroes the parked FT: a core holding less FT than it has
        // parked must revert with the named error, not inside the burn.
        CoreLib.assertLocations(c);

        // Cancel the parked books. They are protocol-held, so no holder's FT burns and the holders'
        // claim is untouched.
        uint256 zR = c.zR;
        uint256 zF = c.zF;
        c.zR = 0;
        c.zF = 0;
        CoreLib.burn(c, zF, zR);

        // The escrow keeps the holders' claim, rounded up so floored claims never outrun it; the rest
        // goes to the vault. If the claim exceeds the escrow, release is zero rather than an
        // underflow, so the close always succeeds.
        s.userClaim = Math.mulDiv(s.wF, 1e6, lockedD, Math.Rounding.Ceil);
        s.release = c.sU > s.userClaim ? c.sU - s.userClaim : 0;
        vaultTake = c.qU + c.hU + s.release;
        c.qU = 0;
        c.hU = 0;
        c.sU -= s.release;
        newAU = aU + vaultTake;

        // FRE-PI's P step: the pull, the exercise and the cancellation all move redemption tokens.
        CoreLib.assertLocations(c);

        emit ITerminator.Terminated(id, c.lockedD, s.wF, vaultTake);
    }
}
