// What an enforced termination can return. Own file: by topic only; it could join mark_termination_declaration.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// MV-RC-51: an enforced termination can return with the theta clock's close report.
rule rcMvAnEnforcedTerminationCanReturnOnTheCloseReport(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    DataTypes.ThetaOutcome outcome;
    uint256 vaultTake;
    outcome, vaultTake = _MetaVifi.enforceTermination(e, id);

    satisfy(outcome == DataTypes.ThetaOutcome.Closed, "the clock reports the close and the call returns");
}

// MV-RC-52: an enforced termination can return with an outcome other than the theta clock's close report.
rule rcMvAnEnforcedTerminationCanReturnOnAnotherReport(env e, bytes32 id) {
    setupMetaVifiValidState(e);

    DataTypes.ThetaOutcome outcome;
    uint256 vaultTake;
    outcome, vaultTake = _MetaVifi.enforceTermination(e, id);

    satisfy(outcome != DataTypes.ThetaOutcome.Closed, "the clock reports no close and the call returns");
}
