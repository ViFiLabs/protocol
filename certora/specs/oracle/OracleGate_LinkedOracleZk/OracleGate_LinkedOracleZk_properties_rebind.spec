// After a rebind to new parameters, poke never accepts, and can accept, the print whose proof used the old ones. Own file: by topic only.

import "setup/OracleGate_LinkedOracleZk_base.spec";
import "OracleGate_LinkedOracleZk_valid_state.spec";

// GZ-HL-04: after a rebind to another parameters hash, poke never accepts the print proven under the old one.
rule hlGzARebindRetiresThePrintOfTheOldRequest(env e1, env e2, DataTypes.RateProofRequestParams request) {
    setupOracleGateLinkedOracleZkValidState(e1);
    require(e2.block.timestamp >= e1.block.timestamp, "SAFE: the poke comes at or after the rebind");
    bool otherRequest = request.parametersHash != ghostOzProofRequestParametersHash;

    _OracleGate.bindProofRequest(e1, ghostOgCurrencyId, request);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e2, ghostOgCurrencyId);

    assert(otherRequest => !accepted, "no print proven under a retired request becomes the accepted rate");
}

// GZ-RC-08: after a rebind to another parameters hash, poke can accept the print proven under the old one.
rule rcGzARebindCanLeaveThePrintOfTheOldRequestAcceptable(env e1, env e2, DataTypes.RateProofRequestParams request) {
    setupOracleGateLinkedOracleZkValidState(e1);
    require(e2.block.timestamp >= e1.block.timestamp, "SCOPE: the poke comes at or after the rebind");
    bool otherRequest = request.parametersHash != ghostOzProofRequestParametersHash;

    _OracleGate.bindProofRequest(e1, ghostOgCurrencyId, request);

    bool accepted; uint256 newRate; DataTypes.RejectReason reason;
    accepted, newRate, reason = _OracleGate.poke(e2, ghostOgCurrencyId);

    satisfy(otherRequest && accepted, "a retired request's print is accepted after the rebind");
}
