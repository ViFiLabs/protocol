// A stored print is rewritten only above the gate's floor, or cleared by a rebind. Own file: by topic only.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_properties_definitions.spec";

// --- variable_transitions ---

// OZ-VT-02a: a stored print is rewritten only above the gate's floor, or cleared by a rebind.
// NOTE: The floor is the gate's newest accepted print, waiting or live, which the fixed publishRate orders a proof by.
rule vtOzAPrintIsRewrittenOnlyAboveTheGatesFloorOrClearedByARebind(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_OZ(f) } {
    env eFunc;
    SETUP_FULL_OZ(e, eFunc);

    address gateAddress = _OracleZk.gate();
    mathint floorBefore = ghostOgCvlLastAcceptedPublishedAt64[gateAddress][ghostOzCurrencyId];
    mathint stampBefore = ghostOzPrintPublishedAt64;
    mathint rateBefore = ghostOzPrintRate128;

    f(eFunc, args);

    bool printMoved = ghostOzPrintPublishedAt64 != stampBefore || ghostOzPrintRate128 != rateBefore;
    bool cleared = ghostOzPrintPublishedAt64 == 0 && ghostOzPrintRate128 == 0;
    bool rebind = f.selector == sig:registerProofRequest(bytes32, DataTypes.RateProofRequestParams).selector;

    assert(printMoved => ghostOzPrintPublishedAt64 > floorBefore || (cleared && rebind),
        "a print is rewritten only above the gate's floor, or cleared by a rebind");
}

// --- high_level ---

// OZ-HL-16a: registering a proof request clears its own currency's stored print.
rule hlOzRegisterProofRequestClearsItsOwnPrint(env e, bytes32 id, DataTypes.RateProofRequestParams request) {
    setupOracleZkValidState(e);

    _OracleZk.registerProofRequest(e, id, request);

    uint256 rateAfter; uint64 publishedAfter;
    rateAfter, publishedAfter = _OracleZk.latestPrint(e, id);

    assert(rateAfter == 0 && publishedAfter == 0, "a rebind clears its own currency's stored print");
}

// OZ-HL-16b: registering a proof request keeps every other currency's stored print.
rule hlOzRegisterProofRequestKeepsEveryOtherCurrencysPrint(env e, bytes32 id, bytes32 otherId,
    DataTypes.RateProofRequestParams request)
{
    setupOracleZkValidState(e);

    uint256 rateBefore; uint64 publishedBefore;
    rateBefore, publishedBefore = _OracleZk.latestPrint(e, otherId);

    _OracleZk.registerProofRequest(e, id, request);

    uint256 rateAfter; uint64 publishedAfter;
    rateAfter, publishedAfter = _OracleZk.latestPrint(e, otherId);

    assert(otherId != id => rateAfter == rateBefore && publishedAfter == publishedBefore,
        "a rebind keeps every other currency's stored print as it was");
}
