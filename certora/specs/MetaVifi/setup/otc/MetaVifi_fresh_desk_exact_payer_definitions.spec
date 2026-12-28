// A fresh desk with no rent accrued, and a caller that pays exactly what is owed. A run file's own spec binds both.

import "MetaVifi_fresh_desk_definitions.spec";
import "../../../shared/models/VARQCallback_cvl.spec";

// The body of mvDeskNeverFilled with the rent pinned too, for a spec that overrides that function with this one.
function mvDeskNeverFilledAndNoRent(env e, bytes32 id) {
    DataTypes.OtcNet net = _MetaVifi.deskTotalsOf(e, id);
    require(net.fiat == 0 && net.usdc == 0, "SCOPE: a fresh desk, no earlier fill: its running totals are zero");
    mvRealNoRent();
}

// The shared payVARQCallbackCVL without its free payment and its gift, for a spec that overrides that function.
function mvPayExactlyWhatIsOwed(address payer, address core, bytes32 id, address token, uint256 owed) {
    ghostVARQCallbackCalls = ghostVARQCallbackCalls + 1;
    ghostVARQCallbackLastPayer = payer;
    ghostVARQCallbackLastId = id;
    ghostVARQCallbackLastToken = token;
    ghostVARQCallbackLastOwed256 = owed;
    ghostVARQCallbackLastPaid256 = owed;
    if (owed > 0) {
        require(transferERC20CVL(token, payer, core, owed),
            "SCOPE: the caller pays exactly what the core asks and gives no other token");
    }
}
