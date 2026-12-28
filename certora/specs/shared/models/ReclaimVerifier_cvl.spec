using ReclaimVerifierStub as _ReclaimVerifierStub;

methods {
    // PROVER: a revert raised inside a CVL summary is not seen by a catching caller, so the verifier is Solidity
    // SAFE: one verdict per claim identifier and signed time, a pair no two publications of one currency share
    function _.verifyProof(Reclaim.Proof proof) external => DISPATCHER(true) UNRESOLVED;
    // SAFE: the bound verifier's epoch getter, a view that never reverts; one free epoch per verifier answers every
    // call, a stub's included, so a publication and the reads around it see the same epoch
    function _.currentEpoch() external => ghostRvCurrentEpoch32[calledContract] expect uint32 ALL;

    function _ReclaimVerifierStub.refuses(bytes32, uint32) external returns (bool) envfree;
    function _ReclaimVerifierStub.calls() external returns (uint256) envfree;
    function _ReclaimVerifierStub.lastIdentifier() external returns (bytes32) envfree;
    function _ReclaimVerifierStub.lastTimestampS() external returns (uint32) envfree;
}

// The epoch each verifier reports, free; a rule moves it only for a rotation. A claim of another epoch is refused.
persistent ghost mapping(address => uint32) ghostRvCurrentEpoch32;
