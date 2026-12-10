// A print the gate accepts is not the rate it serves in that block, and a published print can be served in it. Own file: by topic only.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "OracleGate_LinkedOracleZk_valid_state.spec";

// GZ-HL-03: a print the gate accepts is not the rate it serves in the same block.
rule hlGzAnAcceptedPrintIsNotServedInItsOwnBlock(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);

    uint256 rateBefore = _OracleGate.rate(e, ghostOgCurrencyId);

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    uint256 rateAfter = _OracleGate.rate(e, ghostOgCurrencyId);
    assert(rateAfter == rateBefore, "the rate served in a block is the one accepted before it");
}

// GZ-RC-07: a print published in a block can be served in that block.
rule rcGzAPrintCanBeServedInItsOwnBlock(env e, bytes proof) {
    setupOracleGateLinkedOracleZkValidState(e);

    uint256 rateBefore = _OracleGate.rate(e, ghostOgCurrencyId);

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    satisfy(_OracleGate.rate(e, ghostOgCurrencyId) != rateBefore, "a new print is served in its own block");
}
