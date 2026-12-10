// After the verifier rotates to a new epoch, whether poke accepts a print published before it. Own file: by topic only.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "OracleGate_LinkedOracleZk_valid_state.spec";

// GZ-HL-05: after the bound verifier rotates to a new epoch, poke never accepts a print published in the retired one.
// NOTE: The rotation moves the verifier's epoch read to a later epoch; every stored print was published before it.
rule hlGzARotationRetiresThePrintOfTheOldEpoch(env e, uint32 newEpoch) {
    setupOracleGateLinkedOracleZkValidState(e);
    require(ghostOzProofRequestVerifier == _ReclaimVerifierStub, "SCOPE: the bound verifier is the scene's stub");
    require(newEpoch > ghostRvCurrentEpoch32[_ReclaimVerifierStub], "SCOPE: the verifier rotates to a later epoch");

    ghostRvCurrentEpoch32[_ReclaimVerifierStub] = newEpoch;

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e, ghostOgCurrencyId);

    assert(!accepted, "no print published under a retired epoch becomes the accepted rate");
}
