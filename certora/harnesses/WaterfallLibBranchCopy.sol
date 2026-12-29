// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MetaVifi} from "src/MetaVifi.sol";

// Byte-equal copies of src/lib/WaterfallLib.sol's two per-venue branch helpers of markYield (_markLoss, _markGain),
// of the helpers they call (_creditGain, _vaultClaim, _absorbStage, _booked, _escrowTotal, _escrow) and of the
// MarkContext
// struct, so a rule can run one branch for one venue (MV-HL-05a / 05b). Only the two entry functions below are new:
// each forwards its arguments to one helper unchanged. The copies are cut from the source text by a script; a change
// to the source's blocks is a rebuild. Re-copied from the final source (c79c3891): MarkContext's readGas and
// _markLoss's gas-capped principal() read.
// Re-cut from the client's main (09b858ed): MarkContext's rateBps and elapsed, _markLoss's readWord read and third
// return (markLossStep returns the first two), _markGain's gain allowance, the shared _booked total.
library WaterfallLibBranchCopy {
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

    // MV-HL-05b's entry: markYield's loss branch for one venue, the helper unchanged.
    function markLossStep(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        MarkContext memory ctx
    ) internal returns (uint256 newAU, uint256 shortfall) {
        (newAU, shortfall,) = _markLoss(currencies, currencyIds, aycMarked, ctx);
    }

    // MV-HL-05a's entry: markYield's gain branch for one venue, the helper unchanged.
    function markGainStep(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        mapping(address => uint256) storage aycMarked,
        MarkContext memory ctx
    ) internal returns (uint256 y, uint256 newAU) {
        return _markGain(currencies, currencyIds, aycMarked, ctx);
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
}
