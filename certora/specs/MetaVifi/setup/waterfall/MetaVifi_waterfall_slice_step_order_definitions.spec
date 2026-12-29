// The methods entry and the definition of the MetaVifi waterfall slice step order spec, which imports this file.

// The scene is the mark steps scene: its alias, step entries, book reads and venue definition.
import "MetaVifi_waterfall_slice_mark_steps_definitions.spec";

methods {
    function _WaterfallMark.isTerminated(bytes32) external returns (bool) envfree;
}

// The first three registry slots hold distinct ids, as the venue slice's watermark rule reads them.
definition MV_STEP_IDS_DISTINCT() returns bool =
    (_WaterfallMark.currencyCount() <= 1 || _WaterfallMark.currencyAt(0) != _WaterfallMark.currencyAt(1))
    && (_WaterfallMark.currencyCount() <= 2
        || (_WaterfallMark.currencyAt(2) != _WaterfallMark.currencyAt(0)
            && _WaterfallMark.currencyAt(2) != _WaterfallMark.currencyAt(1)));

// The conditions under which a venue's loss step goes through, each named for what it says.

// The step is the loss branch: the venue's value read is below its watermark, as markYield takes it.
function mvStepIsTheLossBranch(address venue, uint256 live) returns bool {
    return live < _WaterfallMark.watermarkOf(venue);
}

// The call sends no ether: markYield runs the branch inside a call that carries none.
function mvStepSendsNoEther(env e) returns bool {
    return e.msg.value == 0;
}

// The books and the Guarantors' fee book fit in one word.
function mvStepBooksFitInAWord(uint256 aU, uint256 tU) returns bool {
    return mvWaterfallBooks(aU) + tU <= max_uint256;
}

// The read backing covers the books and the Guarantors' fee book, so the loss is covered.
function mvStepLossCovered(uint256 aU, uint256 tU, uint256 backing) returns bool {
    return backing >= mvWaterfallBooks(aU) + tU;
}
