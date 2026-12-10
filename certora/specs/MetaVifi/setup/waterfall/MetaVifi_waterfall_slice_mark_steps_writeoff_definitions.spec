// The principal model and the slot escrows of the MetaVifi waterfall slice loss write-off spec.

import "MetaVifi_waterfall_slice_mark_steps_definitions.spec";
import "MetaVifi_waterfall_slice_principal.spec";

// The escrow total the loss step's backing test reads: the books of each of the first three registry slots, an id held
// in two slots counted once per slot, as _escrowTotal sums the whole list; a longer list is cut by loop_iter 3.
function mvWaterfallSlotEscrows() returns mathint {
    uint256 n = _WaterfallMark.currencyCount();
    mathint s0 = n > 0 ? mvWaterfallBooksOf(_WaterfallMark.currencyAt(0)) : 0;
    mathint s1 = n > 1 ? mvWaterfallBooksOf(_WaterfallMark.currencyAt(1)) : 0;
    mathint s2 = n > 2 ? mvWaterfallBooksOf(_WaterfallMark.currencyAt(2)) : 0;
    return s0 + s1 + s2;
}
