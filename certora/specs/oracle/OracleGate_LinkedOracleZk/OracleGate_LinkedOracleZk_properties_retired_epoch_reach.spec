// Whether poke can accept under the stub verifier, and returns refusing after a rotation. Own file: by topic only.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "OracleGate_LinkedOracleZk_valid_state.spec";

// --- reachability ---

// GZ-RC-10: with the scene's stub bound as the verifier, poke can accept a print.
rule rcGzPokeCanAcceptUnderTheStubVerifier(env e) {
    setupOracleGateLinkedOracleZkValidState(e);
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(accepted, "with the stub verifier bound, the gate can accept a print");
}

// GZ-RC-11: after the bound verifier rotates to a new epoch, poke can return and refuse the print it holds.
rule rcGzARotationLeavesAPokeThatReturnsRefusing(env e, uint32 newEpoch) {
    setupOracleGateLinkedOracleZkValidState(e);
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    require(newEpoch > ghostRvCurrentEpoch32[_ReclaimVerifierStub], "SCOPE: the verifier rotates to a later epoch");

    ghostRvCurrentEpoch32[_ReclaimVerifierStub] = newEpoch;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    satisfy(!accepted, "after the rotation, a poke returns and refuses");
}
