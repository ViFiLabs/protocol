// publishRate refuses a claim naming another epoch than the verifier's, and can store a print from one. Own file: its own epoch stub.

import "OracleZk_valid_state.spec";
import "setup/OracleZk_solo.spec";
import "setup/OracleZk_properties_definitions.spec";

using ReclaimVerifierEpochStub as _ReclaimVerifierEpochStub;

methods {
    function _ReclaimVerifierEpochStub.calls() external returns (uint256) envfree;
    function _ReclaimVerifierEpochStub.lastEpoch() external returns (uint32) envfree;
    function _ReclaimVerifierEpochStub.currentEpoch() external returns (uint32) envfree;
}

// The epoch stub's getter reads the epoch the verifier model answers OracleZk with for the stub, so these rules read
// the epoch a publication was checked against.
hook Sload uint32 epoch _ReclaimVerifierEpochStub.currentEpoch {
    require(epoch == ghostRvCurrentEpoch32[_ReclaimVerifierEpochStub],
        "SAFE: the stub's stored epoch, free and written by nothing, is the model's free epoch for the stub");
}

// OZ-RV-14: publishRate refuses a proof whose claim names an epoch other than its verifier's current one.
rule rvOzPublishRateRefusesAClaimOfAnotherEpoch(env e, bytes proof) {
    setupOracleZkValidState(e);
    require(ghostOzProofRequestVerifier == _ReclaimVerifierEpochStub, "SCOPE: the bound verifier is the epoch stub");

    uint256 callsBefore = _ReclaimVerifierEpochStub.calls();

    _OracleZk.publishRate@withrevert(e, ghostOzCurrencyId, proof);
    bool reverted = lastReverted;

    bool asked = _ReclaimVerifierEpochStub.calls() != callsBefore;
    assert(asked && _ReclaimVerifierEpochStub.lastEpoch() != _ReclaimVerifierEpochStub.currentEpoch() => reverted,
        "a claim of another epoch than the verifier's is refused");
}

// OZ-RC-04: publishRate can store a print from a claim of another epoch than its verifier's current one.
rule rcOzPublishRateCanStoreAPrintOfAnotherEpoch(env e, bytes proof) {
    setupOracleZkValidState(e);
    require(ghostOzProofRequestVerifier == _ReclaimVerifierEpochStub, "SCOPE: the bound verifier is the epoch stub");

    _OracleZk.publishRate(e, ghostOzCurrencyId, proof);

    satisfy(_ReclaimVerifierEpochStub.lastEpoch() != _ReclaimVerifierEpochStub.currentEpoch(),
        "a print stands on a claim of a past epoch");
}
