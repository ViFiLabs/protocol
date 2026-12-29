// A desk that has never filled. The conf lists the core's harness of otc_totals/, which reads the desk's totals.

import "../core/MetaVifi_real_registration_definitions.spec";

// The desk's cap reads both totals in the code, and the stand-in for that cap does not, so a rule that fills pins them.
function mvDeskNeverFilled(env e, bytes32 id) {
    DataTypes.OtcNet net = _MetaVifi.deskTotalsOf(e, id);
    require(net.fiat == 0 && net.usdc == 0, "SCOPE: a fresh desk, no earlier fill: its running totals are zero");
}
