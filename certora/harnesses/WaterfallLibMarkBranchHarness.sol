// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {WaterfallLibMarkHarness} from "./WaterfallLibMarkHarness.sol";
import {WaterfallLibBranchCopy} from "./WaterfallLibBranchCopy.sol";
import {AycLib} from "src/lib/AycLib.sol";

// The waterfall slice's harness plus one entry per branch of markYield's per-venue step (MV-HL-05a gain / 05b loss),
// each running WaterfallLibBranchCopy's byte-equal copy of the branch helper on this contract's storage. A subclass, so
// the slice harness's own scenes gain no door. Each entry builds the context as markYield's loop
// does for one venue: the venue's own watermark as `marked`, the branch taken by the loop's own test (`live <
// marked` for a loss); the other figures arrive free, the one the branch does not read left zero. The read gas is the
// venue's own registry entry, as markYield's loop sets it, left free with the rest of this contract's storage.
contract WaterfallLibMarkBranchHarness is WaterfallLibMarkHarness {
    // MV-HL-05a: the gain branch for one venue.
    function markGainStep(address venue, uint256 live, uint256 aU, uint256 tU, uint256 gainBacking)
        external
        returns (uint256 y, uint256 newAU)
    {
        uint256 marked = aycMarked[venue];
        require(live >= marked, "the loss branch");
        WaterfallLibBranchCopy.MarkContext memory ctx = WaterfallLibBranchCopy.MarkContext({
            venue: venue, marked: marked, live: live, aU: aU, tU: tU, backing: 0, gainBacking: gainBacking,
            readGas: ayc.params[venue].readGas, rateBps: ayc.params[venue].maxGainRateBps,
            elapsed: AycLib.stampMark(venue) // 09b858ed: the loop stamps the venue's mark and sets the rate first
        });
        return WaterfallLibBranchCopy.markGainStep(currencies, currencyIds, aycMarked, ctx);
    }

    // MV-HL-05b: the loss branch for one venue.
    function markLossStep(address venue, uint256 live, uint256 aU, uint256 tU, uint256 backing)
        external
        returns (uint256 newAU, uint256 shortfall)
    {
        uint256 marked = aycMarked[venue];
        require(live < marked, "the gain branch");
        WaterfallLibBranchCopy.MarkContext memory ctx = WaterfallLibBranchCopy.MarkContext({
            venue: venue, marked: marked, live: live, aU: aU, tU: tU, backing: backing, gainBacking: 0,
            readGas: ayc.params[venue].readGas, rateBps: 0,
            elapsed: AycLib.stampMark(venue) // 09b858ed: the loop stamps the venue's mark before either branch
        });
        return WaterfallLibBranchCopy.markLossStep(currencies, currencyIds, aycMarked, ctx);
    }
}
