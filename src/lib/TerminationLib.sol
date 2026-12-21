// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IRent} from "src/interfaces/core/IRent.sol";
import {ICircuitBreaker} from "src/interfaces/core/ICircuitBreaker.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {ThetaClockLib} from "src/lib/ThetaClockLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {MetaVifi, USDC_TO_WAD, IssAMMHook, PULL_ROUNDINGS_PER_CURRENCY} from "src/MetaVifi.sol";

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
    /// @dev Capped at the book, so rounding never pays out another Guarantor's rent. After a write-down, each
    /// claim is paid the share of its rent the book still holds. No termination gate: the rent stays claimable
    /// @dev Reads the venues before the hook settles anything, to refuse while rent stands and a loss past the
    /// vault's books is still to be booked: the raise cuts the rent first, so a claim paid ahead of it would move
    /// the cut onto the other Guarantors or the holders. With no rent, or with the loss booked, nobody is refused
    /// @dev Refuses while a venue holding value reads untrusted inside its freeze window, the state in which the vault
    /// refuses to price: the venue then reads at its mark, so a loss on it is not seen
    function claimRent(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        bytes32 id,
        address holder
    ) external returns (uint256 usdcOut) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);

        (uint256 past, uint256 rent,,) = _lossPastVault(currencies, currencyIds, ayc, aycMarked, ctx, true);
        if (rent != 0 && past > _roundingTolerance(currencyIds)) revert Errors.Core__RentWaitsForWriteDown(past);

        uint256 claim = IssAMMHook(address(c.ssammKey.hooks)).settleRent(holder);
        uint256 owed = c.bU + c.bLossU;
        if (claim > owed) claim = owed;
        usdcOut = owed == 0 ? 0 : Math.mulDiv(claim, c.bU, owed);
        c.bLossU -= claim - usdcOut;
        c.bU -= usdcOut;

        emit IRent.RentClaimed(id, holder, usdcOut);
    }

    /// @dev Burns fiatAmount of the caller's FT and returns the claim at lockedD, rounded down, times the share
    /// of the escrow that no loss has cut. The escrow and the cut together fall by the whole claim. The door
    /// checks the currency is terminated, then funds and pays the USDC
    /// @dev Termination leaves the escrow holding the holders' claim rounded up, so floored payouts do not
    /// outrun it; Core__ClaimExceedsEscrow refuses one that would
    /// @dev The cut is booked by the raise, so a claim reads the venues only to refuse while a loss past the rent
    /// is still to be booked: a claim paid in full ahead of it would leave the later claims to bear it
    /// @dev Refuses while a venue holding value reads untrusted inside its freeze window, the state in which the vault
    /// refuses to price: the venue then reads at its mark, so a loss on it is not seen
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
        uint256 owed = c.sU + c.sLossU;
        if (claim > owed) revert Errors.Core__ClaimExceedsEscrow(claim, owed);

        (uint256 past, uint256 rent, uint256 fiat, bool live) =
            _lossPastVault(currencies, currencyIds, ayc, aycMarked, ctx, true);
        if (past > rent && (live || fiat != 0)) {
            // A live currency's position equity stands in front of the holders, so the raise closes it first. With
            // every currency closed, a loss past the rent that still leaves claims standing is one the raise has
            // not booked yet. What is left once the claims are all cut is the loss past every claim: the claims
            // pay nothing and nobody is refused.
            if (past - rent > _roundingTolerance(currencyIds)) {
                revert Errors.Core__ForcedRealizationRequired(past, rent);
            }
        }
        usdcOut = owed == 0 ? 0 : Math.mulDiv(claim, c.sU, owed);

        // Effect before the burn and the payout. The claim leaves the escrow and the cut together.
        c.sU -= usdcOut;
        c.sLossU -= claim - usdcOut;

        c.ft.burn(msg.sender, fiatAmount);

        emit ITerminator.Claimed(id, msg.sender, fiatAmount, 0, usdcOut);
    }

    /// @dev The body of MetaVifi.theta, WAD: the ssAMM pool's invariant D now over its D at genesis. D is
    /// solved over the hook's reserves at its own fixed scales, not a live decimals() read, and at the hook's
    /// amplification; the circulating FT is no input. Never reverts: a currency with no genesis D yet reads as
    /// type(uint256).max, above any floor, and an empty or one-sided pool reads as zero. A pool whose D settles
    /// in neither reserve order reads the sum of its reserves, an upper bound of D, so no pool reads low
    function theta(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => uint256) storage genesisDOf,
        bytes32 id
    ) external view returns (uint256) {
        return _theta(CoreLib.currency(currencies, id), genesisDOf[id]);
    }

    /// @dev The body of MetaVifi.terminationPending: true while any live currency is cosigned, reads below its
    /// theta floor, or has breached for at least half a grace window. The core passes its registry and clocks by
    /// reference plus the constants it cannot read across a delegatecall, so only a wrapper stays on the core
    function terminationPending(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(bytes32 => uint256) storage cosignedAtOf,
        mapping(bytes32 => uint256) storage thetaMinOf,
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        mapping(bytes32 => uint256) storage genesisDOf,
        uint256 globalPausedUntil,
        uint256 graceWindow,
        uint256 cosignLapse,
        uint256 pendingGraceDivisor
    ) external view returns (bool) {
        for (uint256 i = 0; i < currencyIds.length; i++) {
            bytes32 id = currencyIds[i];
            if (currencies[id].terminated) continue;
            // Scoped to its own block so the cosign read holds no stack slot during the checks below.
            {
                uint256 cosignedAt = cosignedAtOf[id];
                if (cosignedAt != 0 && block.timestamp - cosignedAt < cosignLapse) return true;
            }
            if (_thetaBelowFloor(currencies, genesisDOf, thetaMinOf, id)) return true;
            if (
                ThetaClockLib.breachTime(clocks[id], block.timestamp, pausedUntilOf[id], globalPausedUntil)
                        * pendingGraceDivisor >= graceWindow
            ) return true;
        }
        return false;
    }

    /// @dev Whether id reads below its theta floor. A helper of terminationPending, so the loop there does not
    /// carry the registry across the theta read
    function _thetaBelowFloor(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => uint256) storage genesisDOf,
        mapping(bytes32 => uint256) storage thetaMinOf,
        bytes32 id
    ) private view returns (bool) {
        return _theta(CoreLib.currency(currencies, id), genesisDOf[id]) < thetaMinOf[id];
    }

    /// @dev Records id's genesis D from the pool as it stands, once: the call returns at once when a genesis D
    /// is already recorded. MetaVifi calls it after the Issuer's seed deposit, the first deposit a pool takes
    /// and the one that opens it, so the pool then holds only the seed and its D is the genesis D
    function recordGenesisD(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => uint256) storage genesisDOf,
        bytes32 id
    ) external {
        if (genesisDOf[id] != 0) return;
        genesisDOf[id] = _invariant(CoreLib.currency(currencies, id));
    }

    /// @notice Moves id's breach clock to now, at the theta it reads now. Called after every write that
    /// can move theta, so the clock measures each stretch below the floor: a Guarantor deposit or
    /// withdrawal, the sweep of the pool, a change of the floor, and, as security rather than need, every ssAMM
    /// swap, expansion and contraction, which move none
    /// @return Where the clock stands after the step; only enforceTermination acts on it
    function syncTheta(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        mapping(bytes32 => uint256) storage thetaMinOf,
        mapping(bytes32 => uint256) storage genesisDOf,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        bytes32 id,
        uint256 grace
    ) external returns (DataTypes.ThetaOutcome) {
        (DataTypes.ThetaClock memory k, bool opened) =
            _syncTheta(currencies, clocks, thetaMinOf, genesisDOf, pausedUntilOf, id, grace);
        if (k.breachedAt == 0) return DataTypes.ThetaOutcome.Sound;
        if (opened) return DataTypes.ThetaOutcome.Checkpointed;
        if (!k.due(block.timestamp, pausedUntilOf[id], pausedUntilOf[bytes32(0)], grace)) {
            return DataTypes.ThetaOutcome.Curing;
        }
        return DataTypes.ThetaOutcome.Closed;
    }

    /// @dev The body of MetaVifi.pause: bounds the duration, checks the scope, settles the previous window
    /// on every clock it covers and records the new deadline for that scope. Returns the deadline for the
    /// core to keep for a global pause, whose plain storage variable a delegatecall cannot write
    function pause(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => DataTypes.ThetaClock) storage clocks,
        bytes32[] storage ids,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        uint256 pauseMax,
        bool isGlobal,
        bytes32 ccy,
        uint256 duration
    ) external returns (uint256 until) {
        if (duration > pauseMax) revert Errors.Core__PauseDurationExceedsMax(duration, pauseMax);
        until = block.timestamp + duration;
        if (isGlobal) {
            if (ccy != bytes32(0)) revert Errors.Core__PauseScopeMismatch(ccy);
        } else {
            CoreLib.currency(currencies, ccy); // existence check only; the pause lives in pausedUntilOf
        }
        // The previous window is settled before this one replaces it, so a Guardian that re-pauses, extends or
        // releases early tolls exactly the time it actually stopped. The new window then starts here. An early
        // release (duration == 0) starts nothing, because until is now and there is no time left in it to toll.
        // A global window settles every clock, and the clock counts time that both scopes cover once.
        uint256 gUntil = pausedUntilOf[bytes32(0)];
        if (ccy != bytes32(0)) {
            _repause(clocks, ccy, pausedUntilOf[ccy], gUntil);
        } else {
            for (uint256 i; i < ids.length; ++i) {
                _repause(clocks, ids[i], pausedUntilOf[ids[i]], gUntil);
            }
        }
        pausedUntilOf[ccy] = until;
        emit ICircuitBreaker.PauseSet(isGlobal, ccy, until);
    }

    /// @dev Settles the pause window that is being replaced on one clock, then restarts the clock under the
    /// new deadline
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
        mapping(bytes32 => uint256) storage genesisDOf,
        mapping(bytes32 => uint256) storage pausedUntilOf,
        bytes32 id,
        uint256 grace
    ) private returns (DataTypes.ThetaClock memory k, bool opened) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        k = clocks[id];
        if (c.terminated) {
            // The ssAMM hook syncs inside every swap on its pool. Refusing its call also refuses the swap.
            if (msg.sender == address(c.ssammKey.hooks)) revert Errors.Core__CurrencyTerminated(id);
            return (k, false);
        }

        bool below = _theta(c, genesisDOf[id]) < thetaMinOf[id];
        (uint40 breachedAt, uint40 since, bool wasBelow) = (k.breachedAt, k.since, k.below);
        // The pause deadlines matter only when a stretch below the floor starts or ends.
        bool flips = below != wasBelow;
        opened =
            k.step(below, block.timestamp, flips ? pausedUntilOf[id] : 0, flips ? pausedUntilOf[bytes32(0)] : 0, grace);
        if (k.breachedAt != breachedAt || k.since != since || k.below != wasBelow) clocks[id] = k;
    }

    function _theta(DataTypes.Currency storage c, uint256 genesisD) private view returns (uint256) {
        if (genesisD == 0) return type(uint256).max;
        return Math.mulDiv(_invariant(c), 1e18, genesisD);
    }

    /// @dev The ssAMM pool's D over the hook's reserves scaled to WAD at its amplification, never reverting. D
    /// is solved in key order, then in reverse order; a pool that settles neither way reads the sum of its
    /// reserves. The invariant never exceeds that sum, so that fallback cannot read low, and a dust pool's sum
    /// is dust. An empty or one-sided pool reads zero
    function _invariant(DataTypes.Currency storage c) private view returns (uint256) {
        IssAMMHook hook = IssAMMHook(address(c.ssammKey.hooks));
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        return ssAMMMath.readD(r0 * s0, r1 * s1, hook.amplification());
    }

    /// @dev MetaVifi._raise's body: pulls depth from the live currencies to cover the loss past the vault's
    /// books, writes their hubs down by what it raised, and terminates currencies when the loss passes their
    /// equity or has stood pending past lapseAt. Returns what was raised, what was not, and the new float for the
    /// caller to write back
    /// @dev Unlike MetaVifi._realizationNeed, zero liquid capacity does not revert here: the loss stays
    /// pending, or the forced termination below closes a currency once the loss passes the equity or the window
    /// @dev Once a close was due, what the positions cannot cover writes the Guarantors' rent down, then the
    /// closed currencies' claims once none is live. unmet is what is left past the rent and the holders' claims;
    /// with no close due it is what the pools could not raise
    /// @dev lapseAt is the time after which the open pending-loss record counts as past the window, or zero with no
    /// record open. It makes the close due only while a loss past the vault claim, above the rounding allowance of
    /// the claim gates, still stands at the call
    function raise(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        uint256 lapseAt
    ) external returns (uint256 realized, uint256 unmet, uint256 newAU) {
        uint256 residual;
        bool closeDue;
        // Scoped so the coverage build, which compiles without via_ir, keeps the closing loop's call in reach.
        {
            uint256 vaultClaim;
            (residual, vaultClaim) = _impairmentResidual(currencies, currencyIds, ayc, aycMarked, ctx);
            if (residual <= vaultClaim) revert Errors.Core__ForcedRealizationNotRequired(residual, vaultClaim);
            uint256 need = residual - vaultClaim;
            uint256 total = _liquidCapacityTotal(currencies, currencyIds, ctx.poolManager);
            // The close decision is taken before the pulls, which thin the pools and lower the exit value of the
            // circulating fiat: a currency closes only when the loss passes the unreserved float plus the live
            // currencies' exit-value equity. While the oracle rate equals the protocol rate, a VARQ trade moves that
            // sum by the fee it pays and nothing else; with the two apart, the first expansion moves it by more.
            // A loss that has stood past the window is due whatever the equity covers: the close is then the only
            // way to book it.
            closeDue = residual > _freeFloat(ctx) + WaterfallLib.exitEquity(currencies, currencyIds, ctx.poolManager)
                || _lapsed(currencyIds, lapseAt, need);

            unmet = _pullDepth(currencies, currencyIds, ctx.poolManager, need, total);
            realized = need - unmet;
            // Write the hubs down by what was raised, spread over the live currencies in proportion to
            // their escrow. The pulls above only moved dollars into the hubs, so the live hubs hold at least
            // realized and the stage takes all of it: the amount it returns is not read.
            WaterfallLib.absorbStage(currencies, currencyIds, realized, MetaVifi.VaultStage.HubUsd);
            // Lower the marks of the venues still carrying losses.
            AycLib.lowerWatermarksForRaise(ayc, aycMarked, realized);
        }

        // Close what the equity cannot cover; a loss it covers but the pool could not raise stays pending, and
        // cuts nobody, until it has stood past the window. After the write-down, so the pulls above are not
        // disturbed
        if (closeDue) {
            _forceTerminations(currencies, currencyIds, ayc, aycMarked, ctx);
            // After the closes, so the vault's take is in the float and counts in front of the rent.
            unmet = _writeDownLoss(currencies, currencyIds, ayc, aycMarked, ctx);
        }
        emit IRealizer.Realized(residual, realized, unmet);
        newAU = ctx.aU;
    }

    /// @dev Whether the open pending-loss record has stood past lapseAt with more than the rounding allowance of
    /// the loss past the vault claim still standing
    function _lapsed(bytes32[] storage currencyIds, uint256 lapseAt, uint256 need) private view returns (bool) {
        return lapseAt != 0 && block.timestamp > lapseAt && need > _roundingTolerance(currencyIds);
    }

    /// @dev Books the loss past the vault's books and every position: the Guarantors' rent first, then, once no
    /// currency is live, the closed currencies' claims. Each is cut in proportion to its own book, and the venue
    /// marks fall by the sum of both cuts. The cut of the claims is final: nothing writes it back. Returns unmet,
    /// USDC 6 dp
    function _writeDownLoss(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx
    ) private returns (uint256 unmet) {
        (uint256 past, uint256 rent, uint256 fiat, bool live) =
            _lossPastVault(currencies, currencyIds, ayc, aycMarked, ctx, false);
        uint256 rentCut = Math.min(past, rent);
        uint256 pastRent = past - rentCut;
        // A live currency's position equity stands in front of the holders, so they are cut only with every
        // currency closed.
        uint256 claimsCut = live ? 0 : Math.min(pastRent, fiat);
        _cutRent(currencies, currencyIds, rentCut, rent);
        _cutClaims(currencies, currencyIds, claimsCut, fiat);
        AycLib.lowerWatermarksForRaise(ayc, aycMarked, rentCut + claimsCut);
        unmet = pastRent > fiat ? pastRent - fiat : 0;
    }

    /// @dev Moves cut of the rent books to the lost side, in proportion to each currency's rent, which sums to
    /// rent. Shares round up, so one pass takes the whole cut
    function _cutRent(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 cut,
        uint256 rent
    ) private {
        uint256 remaining = cut;
        for (uint256 i = 0; i < currencyIds.length && remaining > 0; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            uint256 take = Math.min(Math.mulDiv(cut, c.bU, rent, Math.Rounding.Ceil), remaining);
            if (take == 0) continue;
            c.bU -= take;
            c.bLossU += take;
            remaining -= take;
            emit IRealizer.RentWrittenDown(currencyIds[i], take);
        }
    }

    /// @dev Moves cut of the closed currencies' claims to the lost side, in proportion to each currency's
    /// escrow, which sums to fiat. Shares round up, so one pass takes the whole cut
    function _cutClaims(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 cut,
        uint256 fiat
    ) private {
        uint256 remaining = cut;
        for (uint256 i = 0; i < currencyIds.length && remaining > 0; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            uint256 take = Math.min(Math.mulDiv(cut, c.sU, fiat, Math.Rounding.Ceil), remaining);
            if (take == 0) continue;
            c.sU -= take;
            c.sLossU += take;
            remaining -= take;
            emit IRealizer.ClaimsWrittenDown(currencyIds[i], take);
        }
    }

    /// @dev The loss past the vault's books, the Guarantors' rent and the closed currencies' claims, all USDC
    /// 6 dp, and whether any currency is still live. Reads every venue once, after the gas floor of that read, which
    /// also gives the frozen sum the vault prices by; refuseFrozen makes a nonzero sum revert, before any loss is
    /// weighed, for the claim doors. The raise passes false: it books the loss that a frozen venue leaves
    function _lossPastVault(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        bool refuseFrozen
    ) private view returns (uint256 past, uint256 rent, uint256 fiat, bool live) {
        AycLib.requireResidualGas(ayc);
        uint256 backing;
        // Scoped, and the residual read split out, so the coverage build, which compiles without via_ir, keeps
        // ctx in reach.
        {
            (uint256 aycTotal,, uint256 frozenHeld) = AycLib.status(ayc, aycMarked);
            if (refuseFrozen && frozenHeld != 0) revert Errors.Core__ClaimWaitsForFrozenVenue(frozenHeld);
            // The backing is the one WaterfallLib.impairmentResidual forms: idle USDC plus the venues' total.
            backing = ctx.usdc.balanceOf(address(this)) + aycTotal;
        }
        past = _lossPastClaim(currencies, currencyIds, ctx, backing);
        if (past == 0) return (0, 0, 0, false);
        for (uint256 i = 0; i < currencyIds.length; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            rent += c.bU;
            if (c.terminated) fiat += c.sU;
            else live = true;
        }
    }

    /// @dev The residual past the vault claim against backing, USDC 6 dp, or zero when the claim covers it
    function _lossPastClaim(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.CoreContext memory ctx,
        uint256 backing
    ) private view returns (uint256) {
        (uint256 residual, uint256 vaultClaim) = WaterfallLib.residualAgainst(
            currencies, currencyIds, ctx.aU - ctx.aResU, ctx.tU + ctx.aResU, backing
        );
        return residual > vaultClaim ? residual - vaultClaim : 0;
    }

    /// @dev The loss, in raw USDC units, that a claim gate lets through for rounding. Without it, the dust the
    /// raise's pulls leave on a covered loss would keep a claim refused for good
    function _roundingTolerance(bytes32[] storage currencyIds) private view returns (uint256) {
        return PULL_ROUNDINGS_PER_CURRENCY * currencyIds.length;
    }

    /// @dev MetaVifi._runTermination's body: marks the ledger, then closes id through terminate at the rate
    /// locked now. With chosen false the rate is the live spot, pR + rho, and lockedD is ignored; with chosen true
    /// it is lockedD, which must sit in the band lockBand reads. A chosen rate is also refused at any value while a
    /// venue holding value does not answer, or while a loss past the vault's claim, above the rounding allowance of
    /// the claim gates, stands. Both refusals read the venues and are checked before the mark moves anything.
    /// Returns the vault's take, the new float, which the caller must write back, and the loss the final mark
    /// leaves past the vault's claim, which the caller reports once if it is a door and ignores if it is the raise
    function runTermination(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        bytes32 id,
        uint256 lockedD,
        bool chosen
    ) public returns (uint256 vaultTake, uint256 newAU, uint256 pastClaim) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        if (chosen) {
            (uint256 minLockedD, uint256 maxLockedD) = lockBand(ctx.poolManager, c);
            if (lockedD < minLockedD || lockedD > maxLockedD) {
                revert Errors.Core__LockedDOutOfBand(lockedD, minLockedD, maxLockedD);
            }
            _requireSettledBooks(currencies, currencyIds, ayc, aycMarked, ctx);
        }
        uint256 free;
        (free, pastClaim) = _finalMark(currencies, currencyIds, ayc, aycMarked, ctx);
        if (!chosen) lockedD = CoreLib.pR(c) + CoreLib.rho(ctx.poolManager, c);
        (vaultTake, newAU) = terminate(ctx.poolManager, c, id, free + ctx.aResU, lockedD);
    }

    /// @dev Reverts while a venue holding value reads untrusted, since the mark then values it at its last mark and
    /// a fall behind the silence is not seen, or while a loss past the vault's claim stands above the rounding
    /// allowance. The loss is read before the mark: the mark absorbs into the float and the claim together, so the
    /// loss past the claim is the same either side of it. A close at a chosen rate could otherwise pay the vault less
    /// than the exit-value equity that covers the loss, and leave it standing
    function _requireSettledBooks(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx
    ) private view {
        AycLib.requireResidualGas(ayc);
        (uint256 aycTotal, address[] memory silent,) = AycLib.status(ayc, aycMarked);
        for (uint256 i = 0; i < silent.length; i++) {
            if (aycMarked[silent[i]] != 0) revert Errors.Core__TerminateAtVenueSilent(silent[i]);
        }
        uint256 past = _lossPastClaim(currencies, currencyIds, ctx, ctx.usdc.balanceOf(address(this)) + aycTotal);
        if (past > _roundingTolerance(currencyIds)) revert Errors.Core__TerminateAtLossStands(past);
    }

    /// @dev The band a chosen lock rate must sit in, WAD: from the protocol rate up to the average rate an exit of
    /// all the circulating fiat pays through the vpAMM, the same quantity the NAV prices that fiat by. Without
    /// circulating fiat, or when the exit buys no redemption token, the top is the live spot pR + rho. The top is
    /// never below the spot, so the spot lock every other door uses is inside the band
    function lockBand(IPoolManager poolManager, DataTypes.Currency storage c)
        private
        view
        returns (uint256 minLockedD, uint256 maxLockedD)
    {
        minLockedD = CoreLib.pR(c);
        (uint256 xR, uint256 yF) = CoreLib.curveReserves(poolManager, c);
        maxLockedD = exitAverageRate(c.ft.totalSupply() - yF - c.zF, xR, yF, minLockedD);
        if (maxLockedD == 0) maxLockedD = minLockedD + CoreLib.rho(poolManager, c);
    }

    /// @dev The average rate an exit of wF pays through the vpAMM, WAD: wF over the redemption tokens the exit buys
    /// and exercises, rounded up so the dollars owed at this rate never exceed the exit value. Zero when pR or wF
    /// is zero or the exit buys no redemption token. Internal so it can be exercised alone
    function exitAverageRate(uint256 wF, uint256 xR, uint256 yF, uint256 pR) internal pure returns (uint256) {
        (, uint256 exitR) = ExitMath.tryOptimalR(wF, xR, yF, pR);
        return exitR == 0 ? 0 : Math.mulDiv(wF, 1e18, exitR, Math.Rounding.Ceil);
    }

    /// @dev The mark before a close. The loss it cannot absorb is not escalated, on purpose: escalating here would
    /// re-enter the raise that may be closing the currency. Only the unreserved float absorbs a loss, as in
    /// MetaVifi._markLedger. Returns the loss-absorbing float after the mark and the loss left past the vault's
    /// claim, read off the books against the backing the mark read before the close moves anything: no venue is read
    /// again, and each venue's fall counts once
    function _finalMark(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx
    ) private returns (uint256 free, uint256 pastClaim) {
        uint256 backing;
        (, free,, backing) = WaterfallLib.markYield(
            currencies, currencyIds, aycMarked, ctx.aU - ctx.aResU, ctx.tU + ctx.aResU, ctx.usdc, ayc
        );
        (uint256 residual, uint256 vaultClaim) =
            WaterfallLib.residualAgainst(currencies, currencyIds, free, ctx.tU + ctx.aResU, backing);
        if (residual > vaultClaim) pastClaim = residual - vaultClaim;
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
                // A terminated currency has no capacity: skipped before the library call that would return zero.
                if (currencies[id].terminated) continue;
                uint256 capacity = AirlockLib.liquidCapacity(currencies, poolManager, id);
                // The same split ViFiLens.realizationShare reports.
                uint256 want = pass == 0 ? Math.mulDiv(need, capacity, total) : remaining;
                if (want > capacity) want = capacity;
                if (want > remaining) want = remaining;
                if (want == 0) continue;

                // liquidCapacity is in USDC 6 dp at par, so scaling by USDC_TO_WAD gives redemption
                // tokens.
                (, uint256 raised) = AirlockLib.removeDepth(currencies, poolManager, id, want * USDC_TO_WAD);
                remaining -= raised;
            }
        }
    }

    /// @dev Runs _forceTermination over every registered currency, in registration order. raise calls it only
    /// when a close is due: the loss passed the equity, or a pending loss passed the window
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

    /// @dev Terminates id while a loss past the vault's books, above the rounding allowance of the claim gates, is
    /// still open, and writes the new float into ctx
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
        // What an earlier close or the pulls left within the allowance is dust, not a reason to close a live currency.
        if (residual <= vaultClaim + _roundingTolerance(currencyIds)) return;

        // The mark inside a forced close reports no loss past the claim: the raise reports once through Realized,
        // whatever the number of closes.
        (, ctx.aU,) = runTermination(currencies, currencyIds, ayc, aycMarked, ctx, id, 0, false);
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

    /// @dev ViFiLens.liquidCapacityTotal: the liquid capacity summed over the registry, USDC 6 dp
    function _liquidCapacityTotal(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        IPoolManager poolManager
    ) private view returns (uint256 total) {
        for (uint256 i = 0; i < currencyIds.length; i++) {
            bytes32 id = currencyIds[i];
            // A terminated currency has no capacity: skipped before the library call that would return zero.
            if (currencies[id].terminated) continue;
            total += AirlockLib.liquidCapacity(currencies, poolManager, id);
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
