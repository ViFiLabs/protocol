// A forced termination closes nothing while the vault's claim covers the loss. Own file: by topic only.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

// MV-UT-67: a forced termination closes nothing while the vault's claim covers the unbooked loss.
rule utMvNoForcedCloseWhileTheClaimCoversTheLoss(env e, bytes32 id) {
    setupMvRaiseSlice(id);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);
    ghostRaiseSliceClosed = false;

    _MetaVifiRaise.forceTermination(e, id);

    assert(residual <= vaultClaim => !ghostRaiseSliceClosed, "nothing is closed while the vault claim covers the loss");
}
