// A push to a hub moves no more than the deployable float. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-33: a push to a hub moves no more than the deployable float, which the unbooked loss lowers.
rule hlMvAHubPushMovesWithinTheDeployableFloat(env e, bytes32 id, uint256 amount) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;
    mathint unreserved = ceiling > ghostMvAResU256 ? ceiling - ghostMvAResU256 : 0;
    mathint bufferFloor = _MetaVifi.navL(e) / BUFFER_FLOOR_DIVISOR_MV_CVL();
    mathint deployable = unreserved > bufferFloor ? unreserved - bufferFloor : 0;

    _MetaVifi.pushToHub(e, id, amount);

    assert(amount <= deployable, "the hub takes at most the deployable float net of the loss");
}
