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
