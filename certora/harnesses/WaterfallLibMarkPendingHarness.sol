// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {WaterfallLibMarkHarness} from "./WaterfallLibMarkHarness.sol";
import {WaterfallLibPendingCopy} from "./WaterfallLibPendingCopy.sol";

// The waterfall slice's harness plus two entries for markYield's pending-gain credit after the venue loop (MV-HL-05f /
// MV-HL-150e; with the float line, MV-HL-150f), running WaterfallLibPendingCopy's byte-equal copy of the block on this
// contract's storage. A subclass, so the slice harness's own scenes gain no door. Each entry builds the context as
// markYield's loop leaves it: the float, the senior claims and the gain backing arrive free (the tail's shortfall too);
// the per-venue fields, which the block does not read, stay zero.
contract WaterfallLibMarkPendingHarness is WaterfallLibMarkHarness {
    // MV-HL-05f / MV-HL-150e: the pending-gain credit after the venue loop.
    function markPendingStep(uint256 aU, uint256 tU, uint256 gainBacking) external returns (uint256 y) {
        WaterfallLibPendingCopy.MarkContext memory ctx = WaterfallLibPendingCopy.MarkContext({
            venue: address(0), marked: 0, live: 0, aU: aU, tU: tU, backing: 0, gainBacking: gainBacking, readGas: 0,
            rateBps: 0, elapsed: 0 // 09b858ed's two new fields, unread by the pending branch like the zeros above
        });
        return WaterfallLibPendingCopy.markPendingStep(currencies, currencyIds, ayc, ctx);
    }

    // MV-HL-150f: markYield's tail after the venue loop, the loop's float and shortfall arriving free.
    function markPendingTail(uint256 aU, uint256 tU, uint256 gainBacking, uint256 shortfall)
        external
        returns (uint256 y, uint256 newAU, uint256 shortfallOut)
    {
        WaterfallLibPendingCopy.MarkContext memory ctx = WaterfallLibPendingCopy.MarkContext({
            venue: address(0), marked: 0, live: 0, aU: aU, tU: tU, backing: 0, gainBacking: gainBacking, readGas: 0,
            rateBps: 0, elapsed: 0 // 09b858ed's two new fields, unread by the pending branch like the zeros above
        });
        return WaterfallLibPendingCopy.markPendingTail(currencies, currencyIds, ayc, ctx, shortfall);
    }
}
