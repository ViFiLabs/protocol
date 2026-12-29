/* ── MUTATION MetaVifi #2683 ──────────────────────────────
 * @desc:   a vault draw past the ceiling is let through for a loss of any size, not only for the rounding dust, so a draw past the float a real loss leaves goes through.
 * @rules:  hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused
 * @conf:   certora/confs/MetaVifi/MetaVifi_high_level_float/high_level_float_draw_dust_free_delivery.conf
 * @target: src/lib/WaterfallLib.sol
 * Was:     (drawFloat, WaterfallLib :310) uint256 tolerated = amount > max && residual <= AYC_ROUNDING_DUST && amount <= ctx.aU ? amount - max : 0;
 * Now:     uint256 tolerated = amount > max && amount <= ctx.aU ? amount - max : 0;
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {ICustodian} from "src/interfaces/core/ICustodian.sol";
import {IManagerFees} from "src/interfaces/core/IManagerFees.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {MetaVifi, USDC_TO_WAD, AYC_ROUNDING_DUST} from "src/MetaVifi.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";

/// @notice The yield mark and impairment waterfall, and the NAV sum, kept out of MetaVifi's bytecode
/// @dev An external library, run by delegatecall on the core's storage. The registry and watermarks arrive
/// as storage references and the core's immutables, such as usdc, as arguments. The float is a plain
/// uint256 and cannot be a reference, so markYield takes it by value and returns the new figure: a caller
/// that drops that return still compiles, and stops moving the float
library WaterfallLib {
    using SafeERC20 for IERC20;

    /// @dev markYield's per-venue figures, grouped in memory so the branch helpers take one pointer and stay
    /// under the stack limit
    struct MarkContext {
        address venue;
        uint256 marked;
        uint256 live;
        uint256 aU;
        uint256 tU;
        uint256 backing;
        uint256 gainBacking;
        uint256 readGas;
        uint256 rateBps;
        uint256 elapsed;
    }

    /// @dev One read of every venue: the total backing, and each venue's value, readability and last update
    struct MarkSnapshot {
        uint256 backing;
        uint256[] values;
        bool[] readable;
        uint256[] updatedAt;
    }

    /// @notice Marks every AYC venue against its watermark and books the gain or loss
    /// @dev A gain is credited to the live currencies' escrow as headroom, in proportion to each one's escrow,
    /// never to the float. A loss is first set against unrecognized gain, with nothing booked. The rest is
    /// absorbed by the vault's claim in order: the float, then each currency's hub, its vault fee share, and
    /// its headroom last, since headroom pays for repricing. What the vault's claim cannot absorb is returned
    /// as shortfall for MetaVifi to realize in the same transaction
    /// @dev A venue books at most its gain allowance a mark: its base, the larger of the watermark and the
    /// adapter's principal, at maxGainRateBps a year for the time since the venue's last mark, counted up to
    /// AYC_GAIN_ELAPSED_CAP. The rest stays unrecognized and books at later marks. Losses are not bounded
    /// @dev Each venue's booked loss is capped at its own fall in value. Terminated currencies take no share
    /// in either direction, but their escrow still counts toward the claims the backing must cover. With no
    /// live currency a gain books nothing and stays unrecognized
    /// @dev Each watermark moves by what was booked: up by the gain booked, down by the loss booked, and not
    /// at all for a loss set against unrecognized gain, so a later recovery is not booked as income. An
    /// emptied venue settles its remaining loss at this mark and clears the watermark when backing covers
    /// it. A nonempty unreadable venue keeps its watermark and is skipped, and its value cannot fund a gain
    /// @dev Gain paid out above a venue's watermark remains pending until readable backing has slack and
    /// a live currency can receive it. A mark only removes the amount it actually credited
    /// @param aU The float that can absorb a loss, USDC 6 dp
    /// @param tU The senior claims no stage absorbs: uncollected manager fees and the float reserved for
    /// redemptions, USDC 6 dp
    /// @return y The gain booked, USDC 6 dp
    /// @return newAU The loss-absorbing float after the mark, USDC 6 dp
    /// @return shortfall Nonzero when a loss stands past the vault's claim, USDC 6 dp. Use it as a flag only:
    /// with several venues it can exceed that loss, whose size is read from the books
    /// @return backing The idle USDC and the venues' value the mark read, USDC 6 dp: what the books are measured
    /// against after the mark, without another read of the venues
    function markYield(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        uint256 aU,
        uint256 tU,
        IERC20 usdc,
        DataTypes.AycRegistry storage registry
    ) external returns (uint256 y, uint256 newAU, uint256 shortfall, uint256 backing) {
        (MarkContext memory ctx, MarkSnapshot memory snapshot) = _markContext(aycMarked, aU, tU, usdc, registry);
        for (uint256 i = 0; i < registry.venues.length; i++) {
            ctx.venue = registry.venues[i];
            ctx.readGas = registry.params[ctx.venue].readGas;
            if (!snapshot.readable[i]) {
                // The freeze window counts from the first mark that sees the silence.
                if (registry.silentSince[ctx.venue] == 0) registry.silentSince[ctx.venue] = block.timestamp;
                emit IAYCRegistry.AdapterUnreadable(ctx.venue, aycMarked[ctx.venue]);
                continue;
            }
            if (registry.silentSince[ctx.venue] != 0) delete registry.silentSince[ctx.venue];
            AycLib.warnAging(ctx.venue, snapshot.updatedAt[i], registry.params[ctx.venue].maxAge);
            ctx.marked = aycMarked[ctx.venue];
            ctx.live = snapshot.values[i];
            ctx.elapsed = AycLib.stampMark(ctx.venue);
            if (ctx.live < ctx.marked) {
                uint256 unmet;
                (ctx.aU, unmet,) = _markLoss(currencies, currencyIds, aycMarked, ctx);
                shortfall += unmet;
            } else {
                ctx.rateBps = registry.params[ctx.venue].maxGainRateBps;
                uint256 bookedGain;
                (bookedGain, ctx.aU) = _markGain(currencies, currencyIds, aycMarked, ctx);
                y += bookedGain;
            }
        }
        if (registry.pendingGain != 0) y += _bookPendingGain(currencies, currencyIds, registry, ctx);
        newAU = ctx.aU;
        backing = snapshot.backing;
    }

    /// @notice Books the Curator's write-down of one silent venue to w through the mark's loss branch
    /// @dev The venue counts at w in the backing, so unrecognized gain absorbs first, then the vault's claim. The
    /// watermark becomes w even when unrecognized gain covers the whole fall. The fall is final: nothing records it
    /// as owed. While the venue stays listed a later read above w books by the mark's ordinary gain rule. The float
    /// arrives and returns as in markYield
    /// @return newAU The loss-absorbing float after the write-down, USDC 6 dp
    /// @return shortfall The loss the vault's claim could not absorb, USDC 6 dp
    function writeDown(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        uint256 aU,
        uint256 tU,
        IERC20 usdc,
        DataTypes.AycRegistry storage registry,
        address venue,
        uint256 w,
        bytes32 evidence
    ) external returns (uint256 newAU, uint256 shortfall) {
        MarkContext memory ctx;
        ctx.venue = venue;
        ctx.marked = aycMarked[venue];
        ctx.live = w;
        ctx.aU = aU;
        ctx.tU = tU;
        ctx.readGas = registry.params[venue].readGas;
        ctx.backing = usdc.balanceOf(address(this)) + AycLib.writeDownTotal(registry, aycMarked, venue, w);
        uint256 booked;
        (newAU, shortfall, booked) = _markLoss(currencies, currencyIds, aycMarked, ctx);
        // A write-down states what the venue is worth, so the watermark moves to w whatever absorbed the fall. A
        // shortfall escalates into the raise, which reads the venue at w.
        aycMarked[venue] = w;
        emit IAYCRegistry.AdapterWrittenDown(venue, w, booked, evidence);
    }

    /// @dev markYield's pending-gain branch: credits what readable backing has slack for and removes it from
    /// the pending amount. Returns the gain booked. Split out for the stack limit
    function _bookPendingGain(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage registry,
        MarkContext memory ctx
    ) private returns (uint256 bookedPending) {
        uint256 booked = _booked(currencies, currencyIds, ctx.aU, ctx.tU);
        uint256 slack = ctx.gainBacking > booked ? ctx.gainBacking - booked : 0;
        uint256 fromPending = Math.min(registry.pendingGain, slack);
        bookedPending = _creditGain(currencies, currencyIds, fromPending);
        registry.pendingGain -= bookedPending;
    }

    /// @dev Reads every venue once and derives the backing figures. Split from markYield to stay under the
    /// stack limit in the coverage build
    function _markContext(
        mapping(address => uint256) storage aycMarked,
        uint256 aU,
        uint256 tU,
        IERC20 usdc,
        DataTypes.AycRegistry storage registry
    ) private view returns (MarkContext memory ctx, MarkSnapshot memory snapshot) {
        uint256 total;
        (total, snapshot.values, snapshot.readable, snapshot.updatedAt) = AycLib.snapshot(registry, aycMarked);
        uint256 idle = usdc.balanceOf(address(this));
        snapshot.backing = idle + total;
        ctx.aU = aU;
        ctx.tU = tU;
        ctx.backing = snapshot.backing;
        // A gain may draw only on readable backing after the rounding buffer. A silent
        // venue is held at its last mark and cannot fund a gain.
        uint256 readableBacking = _gainBacking(idle, snapshot.values, snapshot.readable);
        ctx.gainBacking = readableBacking > registry.roundingReserve ? readableBacking - registry.roundingReserve : 0;
    }

    /// @dev Idle USDC plus the value of every venue this pass could read. Split out for the stack limit
    function _gainBacking(uint256 idle, uint256[] memory values, bool[] memory readable)
        private
        pure
        returns (uint256 total)
    {
        total = idle;
        for (uint256 i = 0; i < readable.length; i++) {
            if (readable[i]) total += values[i];
        }
    }

    /// @dev markYield's loss branch for one venue: the unrecognized-gain check, then the vault's claim.
    /// Returns the new float, what the claim could not absorb, and the loss past unrecognized gain. Split out for
    /// the stack limit
    function _markLoss(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        MarkContext memory ctx
    ) private returns (uint256 newAU, uint256 shortfall, uint256 residual) {
        uint256 backing = ctx.backing;
        uint256 booked = _booked(currencies, currencyIds, ctx.aU, ctx.tU);
        // Backing slack absorbs the loss without a ledger write. An empty venue clears its
        // watermark because no future valuation can carry the remainder. The read is low level so that a venue
        // with no code, or one that returns less than a word, counts as not empty and cannot revert the mark.
        bool empty;
        if (ctx.live == 0) {
            (bool answered, uint256 principal) =
                AycLib.readWord(ctx.venue, BaseAYCAdapter(ctx.venue).principal.selector, ctx.readGas);
            empty = answered && principal == 0;
        }
        if (backing >= booked) {
            if (empty) aycMarked[ctx.venue] = 0;
            return (ctx.aU, 0, 0);
        }

        // Otherwise the vault's claim absorbs the uncovered part, capped at this venue's own fall in value.
        residual = Math.min(booked - backing, ctx.marked - ctx.live);
        (shortfall, newAU) = _vaultClaim(currencies, currencyIds, residual, ctx.aU);

        // Past the vault's claim only position equity can meet the loss, which MetaVifi realizes, so the
        // shortfall is returned: a revert would unwind the absorption. The watermark falls by what was
        // booked, not the whole residual, or a later recovery would book a gain against dollars nobody
        // wrote down.
        aycMarked[ctx.venue] = empty ? shortfall : ctx.marked - (residual - shortfall);
    }

    /// @dev markYield's gain branch for one venue: books the gain, up to the unrecognized gain the read
    /// backing allows, to each live currency's escrow in proportion. Split out for the stack limit
    function _markGain(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        MarkContext memory ctx
    ) private returns (uint256 y, uint256 newAU) {
        uint256 booked = _booked(currencies, currencyIds, ctx.aU, ctx.tU);
        // gainBacking leaves out unreadable venues while booked counts every claim, so an unreadable
        // venue cannot fund a gain; what is deferred stays for a later pass.
        uint256 slack = ctx.gainBacking > booked ? ctx.gainBacking - booked : 0;
        uint256 gain = Math.min(ctx.live - ctx.marked, slack);
        // The venue's rate bounds how fast it books; what it cannot book now stays unrecognized for a later mark.
        if (gain != 0) {
            gain = Math.min(gain, AycLib.gainAllowance(ctx.venue, ctx.readGas, ctx.rateBps, ctx.marked, ctx.elapsed));
        }
        y = _creditGain(currencies, currencyIds, gain);
        aycMarked[ctx.venue] = ctx.marked + y; // not live: the floored remainder stays unrecognized
        newAU = ctx.aU;
    }

    /// @dev Credits a backed gain across live escrows using their pre-credit proportions.
    /// Any division residue remains unbooked for a later mark.
    function _creditGain(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 gain
    ) private returns (uint256 credited) {
        uint256 eTotal = _escrowTotal({currencies: currencies, currencyIds: currencyIds, liveOnly: true});
        if (eTotal == 0) return 0;
        for (uint256 i = 0; i < currencyIds.length; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            if (c.terminated) continue;
            uint256 share = Math.mulDiv(gain, _escrow(c), eTotal);
            c.sU += share;
            credited += share;
        }
    }

    /// @dev The vault's claim: the float first, then each currency's hub, its vault fee share, and its
    /// headroom last. Returns what none of them could absorb and the new float
    function _vaultClaim(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 residual,
        uint256 aU
    ) private returns (uint256 shortfall, uint256 newAU) {
        uint256 need = residual;
        uint256 fromFloat = need < aU ? need : aU;
        newAU = aU - fromFloat;
        need -= fromFloat;
        need -= _absorbStage(currencies, currencyIds, need, MetaVifi.VaultStage.HubUsd);
        need -= _absorbStage(currencies, currencyIds, need, MetaVifi.VaultStage.AlphaFees);
        need -= _absorbStage(currencies, currencyIds, need, MetaVifi.VaultStage.Purse);
        shortfall = need;
    }

    /// @dev The body of MetaVifi.drawFloat: pays a vault draw, withholding venue rounding from the payout instead
    /// of booking it, so the vault bears the friction. Returns the new float and reservation, since neither is a
    /// storage pointer a delegatecall can write
    function drawFloat(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        uint256 amount
    ) external returns (uint256 delivered, uint256 newAU, uint256 newResU) {
        (uint256 residual,) = _impairmentResidual(
            currencies, currencyIds, ctx.aU - ctx.aResU, ctx.tU + ctx.aResU, ctx.usdc, ayc, aycMarked
        );
        uint256 max = residual >= ctx.aU ? 0 : ctx.aU - residual;
        uint256 tolerated = amount > max && amount <= ctx.aU ? amount - max : 0; // MUTATION: a loss of any size tolerated
        if (amount > max && tolerated == 0) revert Errors.Core__DrawExceedsMax(amount, max);

        newAU = ctx.aU - amount;
        // The vault can draw its reservation, including one unit of tolerated residue. A draw can exceed
        // the reservation, so release only what that reservation holds.
        newResU = amount < ctx.aResU ? ctx.aResU - amount : 0;
        uint256 friction = _deliverable(ctx.usdc, ayc, aycMarked, amount - tolerated);
        uint256 free = newAU > newResU ? newAU - newResU : 0;
        uint256 absorbed = friction < free ? friction : free;
        newAU -= absorbed;

        delivered = amount - tolerated - (friction - absorbed);
        emit ICustodian.FloatDrawn(amount, absorbed, delivered, ctx.aResU - newResU);
        ctx.usdc.safeTransfer(msg.sender, delivered);
    }

    /// @dev The body of MetaVifi.collectManagerFee: pays booked manager fees, with the purse ranking behind the
    /// reservation. Returns the new float and purse, since neither is a storage pointer a delegatecall can write
    function collectManagerFee(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        DataTypes.CoreContext memory ctx,
        address to,
        uint256 amount
    ) external returns (uint256 newAU, uint256 newTU, uint256 friction) {
        if (to == address(0)) revert Errors.Core__ZeroRecipient();
        if (amount > ctx.tU) revert Errors.Core__FeeExceedsPurse(amount, ctx.tU);
        // The purse ranks behind the reservation: it waits while the float cannot cover it. An unreadable
        // venue reads at its mark, so the gas floor holds before the read that decides.
        if (ctx.aResU != 0) {
            AycLib.requireResidualGas(ayc);
            (uint256 residual,) = _impairmentResidual(
                currencies, currencyIds, ctx.aU - ctx.aResU, ctx.tU + ctx.aResU, ctx.usdc, ayc, aycMarked
            );
            uint256 drawable = residual >= ctx.aU ? 0 : ctx.aU - residual;
            if (drawable < ctx.aResU) revert Errors.Core__ManagerFeeWaitsForReservation(drawable, ctx.aResU);
        }
        newAU = ctx.aU;
        newTU = ctx.tU - amount;

        friction = _deliverable(ctx.usdc, ayc, aycMarked, amount);
        if (friction != 0) {
            uint256 free = newAU > ctx.aResU ? newAU - ctx.aResU : 0;
            uint256 fromFloat = friction < free ? friction : free;
            newAU -= fromFloat;
            uint256 rest = friction - fromFloat;
            if (rest != 0) {
                (uint256 unmet,) = _vaultClaim(currencies, currencyIds, rest, 0);
                if (unmet != 0) revert Errors.Core__FrictionExceedsFloat(friction, free);
            }
        }

        ctx.usdc.safeTransfer(to, amount);
        emit IManagerFees.ManagerFeeCollected(to, amount, friction);
    }

    /// @dev Tops idle USDC up to amount from the listed AYC venues, pulling only the shortfall; a no-op when
    /// idle already covers it. Returns the venues' rounding
    function _deliverable(
        IERC20 usdc,
        DataTypes.AycRegistry storage ayc,
        mapping(address => uint256) storage aycMarked,
        uint256 amount
    ) private returns (uint256 friction) {
        if (usdc.balanceOf(address(this)) >= amount) return 0;
        return AycLib.fund(ayc, aycMarked, usdc, amount);
    }

    /// @dev Books a payout's venue friction that the float could not cover against each live currency's hub,
    /// vault fee share and headroom, in the order a loss takes them. Returns what none of them could absorb
    function absorbFriction(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 friction
    ) external returns (uint256 unmet) {
        (unmet,) = _vaultClaim(currencies, currencyIds, friction, 0);
    }

    /// @dev One stage of the vault's claim, for MetaVifi's realization path. markYield reaches the same body
    /// through the private form
    function absorbStage(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 need,
        MetaVifi.VaultStage stage
    ) external returns (uint256 taken) {
        return _absorbStage(currencies, currencyIds, need, stage);
    }

    /// @dev Takes up to need from one bucket across the live currencies, in proportion to each one's escrow,
    /// and returns what it took. The proportions are read when the stage runs, after earlier stages have
    /// drained. A second pass takes what rounding and capped currencies left, so a stage is drained before
    /// the next one is touched
    /// @dev Skips terminated currencies: their escrow is their holders' claim, and reading their headroom would
    /// let the vault's loss be paid from it
    function _absorbStage(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 need,
        MetaVifi.VaultStage stage
    ) private returns (uint256 taken) {
        uint256 n = currencyIds.length;
        if (need == 0 || n == 0) return 0;
        uint256 eTotal = _escrowTotal({currencies: currencies, currencyIds: currencyIds, liveOnly: true});
        if (eTotal == 0) return 0;

        uint256 remaining = need;
        // The first pass pays each currency's proportional share, capped at what it holds. The second
        // sweeps what the caps left behind, in registration order, so a currency that cannot cover its
        // share does not silently shrink the stage.
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 i = 0; i < n && remaining > 0; i++) {
                DataTypes.Currency storage c = currencies[currencyIds[i]];
                if (c.terminated) continue;
                uint256 have = stage == MetaVifi.VaultStage.HubUsd
                    ? c.hU
                    : stage == MetaVifi.VaultStage.AlphaFees ? c.qU : CoreLib.headroom(c);
                uint256 want = pass == 0 ? Math.mulDiv(need, _escrow(c), eTotal) : remaining;
                if (want > have) want = have;
                if (want > remaining) want = remaining;
                if (stage == MetaVifi.VaultStage.HubUsd) c.hU -= want;
                else if (stage == MetaVifi.VaultStage.AlphaFees) c.qU -= want;
                else c.sU -= want; // headroom is derived from sU, so this spends it
                remaining -= want;
            }
        }
        return need - remaining;
    }

    /// @dev Returns the unbooked loss and what the vault's claim can still absorb, both USDC 6 dp. A loss
    /// above the claim is what opens forced realization and the collateral termination; both read it here
    /// so they agree. The loss is zero while the backing covers every booked claim
    function impairmentResidual(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        uint256 tU,
        IERC20 usdc,
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage aycMarked
    ) external view returns (uint256 residual, uint256 vaultClaim) {
        return _impairmentResidual(currencies, currencyIds, aU, tU, usdc, registry, aycMarked);
    }

    /// @dev impairmentResidual's body, so drawFloat reads the same figures without a second entry point
    function _impairmentResidual(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        uint256 tU,
        IERC20 usdc,
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage aycMarked
    ) private view returns (uint256 residual, uint256 vaultClaim) {
        // The same total as markYield's, or the two would disagree on whether a loss exists. tU counts
        // toward what must be backed, but no stage absorbs it.
        return _residualAgainst(
            currencies, currencyIds, aU, tU, usdc.balanceOf(address(this)) + AycLib.value(registry, aycMarked)
        );
    }

    /// @dev The same figures as impairmentResidual against a backing the caller already holds, which a mark returns,
    /// so that no venue is read again. Pure book arithmetic
    function residualAgainst(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        uint256 tU,
        uint256 backing
    ) external view returns (uint256 residual, uint256 vaultClaim) {
        return _residualAgainst(currencies, currencyIds, aU, tU, backing);
    }

    function _residualAgainst(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        uint256 tU,
        uint256 backing
    ) private view returns (uint256 residual, uint256 vaultClaim) {
        uint256 booked = _booked(currencies, currencyIds, aU, tU);
        residual = booked > backing ? booked - backing : 0;
        vaultClaim = aU + _vaultClaimTotal(currencies, currencyIds);
    }

    /// @dev What the per-currency stages of the vault's claim can absorb, USDC 6 dp: each live currency's
    /// hub, vault fee share and headroom. The Guarantors' rent is left out because it is senior to the
    /// vault. Skips terminated currencies, as _absorbStage does, or it would overstate what the stages can
    /// take. Loops over the whole registry
    function _vaultClaimTotal(mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32[] storage currencyIds)
        private
        view
        returns (uint256 total)
    {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            if (c.terminated) continue;
            total += c.hU + c.qU + CoreLib.headroom(c);
        }
    }

    /// @dev The booked total, USDC 6 dp: the float, the senior claims no stage absorbs, and every currency's
    /// escrow, terminated ones included. Leaving tU out would let a real loss pass as unrecognized gain. One
    /// definition, so the loss mark, the gain mark, the pending-gain credit and the impairment residual cannot
    /// disagree on it
    function _booked(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        uint256 tU
    ) private view returns (uint256) {
        return aU + tU + _escrowTotal({currencies: currencies, currencyIds: currencyIds, liveOnly: false});
    }

    /// @dev The escrow summed over every currency, or over live ones only when liveOnly is set. The backing
    /// check needs every currency, since a terminated one's claims are still owed. The proportional splits
    /// need live ones only, since a terminated currency takes no share of a gain or a loss. Loops over the
    /// whole registry
    function _escrowTotal(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        bool liveOnly
    ) private view returns (uint256 total) {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            if (liveOnly && c.terminated) continue;
            total += _escrow(c);
        }
    }

    /// @dev One currency's escrow: escrowed dollars, hub, and both fee shares, USDC 6 dp. One definition, so
    /// its callers cannot disagree
    function _escrow(DataTypes.Currency storage c) private view returns (uint256) {
        return c.sU + c.hU + c.qU + c.bU;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The L-book's mark                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev MetaVifi's NAV sum, WAD. The spot arm marks the position and parked books. The exit arm
    /// subtracts the circulating fiat's gross exit value from each live currency's dollar books
    function navWad(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        uint256 aU,
        IPoolManager poolManager,
        bool atExitValue
    ) external view returns (uint256 total) {
        total = aU * USDC_TO_WAD;
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            bytes32 id = currencyIds[i];
            DataTypes.Currency storage c = currencies[id];
            // A terminated currency holds its holders' claim and the Guarantors' rent, not the vault's;
            // counting it would price vault shares off dollars owed to others.
            if (c.terminated) continue;
            if (atExitValue) {
                total += _exitEquity(poolManager, c);
                continue;
            }
            (uint256 position, uint256 parked) = _marks(currencies, poolManager, id);
            // qU, not bU: the vault's fee share is its holders' income, while the Guarantors' share is their
            // rent.
            total += (c.qU + c.hU + CoreLib.headroom(c)) * USDC_TO_WAD + position + parked;
        }
    }

    /// @dev MetaVifi.navLP's body: the vpAMM position's value, floored to USDC 6 dp. Reads the vpAMM spot
    /// price, which a swap moves. Zero for a terminated currency
    function navLP(mapping(bytes32 => DataTypes.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        external
        view
        returns (uint256)
    {
        (uint256 position,) = _marks(currencies, poolManager, id);
        return position / USDC_TO_WAD;
    }

    /// @dev The WAD values one currency adds to the NAV: its vpAMM position and its parked books. Every leg is
    /// valued over one divisor, the protocol rate plus the vpAMM price, read once so all four values share it
    /// @dev A parked redemption token is not valued at par: exercising it needs fiat at the protocol rate, and
    /// only the pair together is worth a dollar. Valuing it at par would count the fiat leg twice
    /// @dev The parked books are valued off the zR and zF ledgers, never off token balances, so a donation
    /// cannot inflate the NAV. Any code that moves a parked book must update its ledger
    function _marks(mapping(bytes32 => DataTypes.Currency) storage currencies, IPoolManager poolManager, bytes32 id)
        private
        view
        returns (uint256 position, uint256 parked)
    {
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);
        // Principal only: the vpAMM position earns no fees.
        (uint256 rtAmt, uint256 ftAmt) = CoreLib.reserves(poolManager, c);
        // A terminated currency, or one with no redemption supply, values at zero rather than divide by
        // zero, which would make the NAV and the vault share price revert.
        if (c.terminated || c.rt.totalSupply() == 0) return (0, 0);
        uint256 _rho = CoreLib.rho(poolManager, c);
        uint256 D = CoreLib.pR(c) + _rho;
        position = Math.mulDiv(rtAmt, _rho, D) + Math.mulDiv(ftAmt, 1e18, D);
        parked = Math.mulDiv(c.zR, _rho, D) + Math.mulDiv(c.zF, 1e18, D);
    }

    /// @dev The live currencies' equity at exit value, USDC 6 dp: each one's dollar books less the gross exit
    /// value of its circulating fiat, floored at zero per currency. The float is not counted. Forced termination
    /// closes a currency only past this sum plus the float. While the oracle rate equals the protocol rate, a VARQ
    /// trade moves it by the vault fee share the trade pays and nothing else. With the two apart, the first
    /// expansion re-prices the protocol rate and moves it by more
    function exitEquity(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        IPoolManager poolManager
    ) external view returns (uint256 total) {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            DataTypes.Currency storage c = currencies[currencyIds[i]];
            if (c.terminated) continue;
            total += _exitEquity(poolManager, c);
        }
        return total / USDC_TO_WAD;
    }

    /// @dev One live currency's equity at exit value, WAD: its escrow, hub and vault fee book less the gross
    /// exit value of its circulating fiat. Zero when the exit value is above the books
    function _exitEquity(IPoolManager poolManager, DataTypes.Currency storage c) private view returns (uint256) {
        uint256 assets = (c.sU + c.hU + c.qU) * USDC_TO_WAD;
        uint256 owed = _exitValue(poolManager, c);
        return assets > owed ? assets - owed : 0;
    }

    /// @dev Gross dollars an exit of all circulating fiat would redeem, rounded up to USDC precision.
    function _exitValue(IPoolManager poolManager, DataTypes.Currency storage c) private view returns (uint256) {
        if (c.rt.totalSupply() == 0) return 0;
        (, uint256 pooledF) = CoreLib.reserves(poolManager, c);
        uint256 circulatingF = c.ft.totalSupply() - pooledF - c.zF;
        (uint256 xR, uint256 yF) = CoreLib.curveReserves(poolManager, c);
        uint256 exitR = ExitMath.optimalR(circulatingF, xR, yF, CoreLib.pR(c));
        return Math.ceilDiv(exitR, USDC_TO_WAD) * USDC_TO_WAD;
    }
}
