// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// Byte-equal copies of src/lib/WaterfallLib.sol's pending-gain credit (_bookPendingGain, the branch markYield runs
// after its venue loop), of the helpers it calls (_creditGain, _escrowTotal, _escrow) and of the MarkContext struct, so
// a rule can run the credit alone (MV-HL-05f / MV-HL-150e). Only the two entry functions below are new: their bodies
// are markYield's pending-gain line and, in markPendingTail (MV-HL-150f), the float line after it, unchanged, on their
// arguments. The copies are cut from the source text; a change to the source's blocks is a rebuild. Re-copied from the
// final source (c79c3891), where the block became _bookPendingGain. Re-cut from the client's main (09b858ed):
// MarkContext's rateBps and elapsed, _bookPendingGain's sum through the new shared _booked (copied too).
library WaterfallLibPendingCopy {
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

    // MV-HL-05f / MV-HL-150e's entry: markYield's pending-gain line after the venue loop, the line unchanged.
    function markPendingStep(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage registry,
        MarkContext memory ctx
    ) internal returns (uint256 y) {
        if (registry.pendingGain != 0) y += _bookPendingGain(currencies, currencyIds, registry, ctx);
    }

    // MV-HL-150f's entry: markYield's last two lines after the venue loop, unchanged; the loop's shortfall comes in as
    // shortfall and leaves as it is, since no line here names it.
    function markPendingTail(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32[] storage currencyIds,
        DataTypes.AycRegistry storage registry,
        MarkContext memory ctx,
        uint256 shortfall
    ) internal returns (uint256 y, uint256 newAU, uint256 shortfallOut) {
        if (registry.pendingGain != 0) y += _bookPendingGain(currencies, currencyIds, registry, ctx);
        newAU = ctx.aU;
        shortfallOut = shortfall;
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
