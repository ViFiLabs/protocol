// A print the gate accepts is not the rate it serves in that block. Own file: by topic only.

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
