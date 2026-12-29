// When a forced termination closes nothing; what a raise first asks, realizes and refuses. Own file: by topic only.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

// MV-HL-200: a forced termination closes nothing while the vault's claim covers the unbooked loss.
rule hlMvNoForcedCloseWhileTheClaimCoversTheLoss(env e, bytes32 id) {
    setupMvRaiseSlice(id);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);
    ghostRaiseSliceClosed = false;

    _MetaVifiRaise.forceTermination(e, id);

    assert(residual <= vaultClaim => !ghostRaiseSliceClosed, "nothing is closed while the vault claim covers the loss");
}

// MV-HL-238: a forced termination never closes a currency that is already terminated.
rule hlMvAForcedTerminationNeverClosesATerminatedCurrency(env e, bytes32 id) {
    setupMvRaiseSlice(id);
    require(_MetaVifiRaise.isTerminated(id), "SCOPE: a currency terminated before the call");
    ghostRaiseSliceClosed = false;

    _MetaVifiRaise.forceTermination(e, id);

    assert(!ghostRaiseSliceClosed, "a terminated currency is never closed again");
}

// MV-HL-199: a raise first asks the first registered currency its loss share, up to its capacity.
rule hlMvTheRaiseFirstAsksTheFirstCurrencyItsShare(env e) {
    bytes32 first = _MetaVifiRaise.currencyAt(0);
    setupMvRaiseSlice(first);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);
    mathint capacity = _MetaVifiRaise.liquidCapacity(first);
    mathint total = _MetaVifiRaise.liquidCapacityTotal();
    ghostRaiseSlicePulls = 0;

    _MetaVifiRaise.raise(e);

    mathint share = total > 0 ? (residual - vaultClaim) * capacity / total : 0;
    mathint ask = share < capacity ? share : capacity;
    assert(ask > 0 => ghostRaiseSliceFirstPullId == first && ghostRaiseSliceFirstPullAsk == ask * 1000000000000,
        "the first pull asks the first currency its pro rata share");
}

// MV-HL-197: the raise realizes no more than the unbooked loss past the vault's claim.
rule hlMvTheRaiseRealizesNoMoreThanTheLossPastTheClaim(env e) {
    setupMvRaiseSlice(_MetaVifiRaise.currencyAt(0));
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);

    uint256 realized;
    uint256 unmet;
    realized, unmet = _MetaVifiRaise.raise(e);

    assert(realized <= residual - vaultClaim, "what is realized stays within the loss past the vault claim");
}

// MV-HL-198: a raise's realized and unmet amounts sum to the loss past the vault's claim.
// UNSAFE: the claim on the unmet amount is false at write-offs; by reading, no code fault; we lose it there
rule hlMvTheRaiseReportsWhatItCannotPlaceAsUnmet(env e) {
    setupMvRaiseSlice(_MetaVifiRaise.currencyAt(0));
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);

    uint256 realized;
    uint256 unmet;
    realized, unmet = _MetaVifiRaise.raise(e);

    assert(realized + unmet == residual - vaultClaim, "realized and unmet add up to the loss the claim leaves");
}

// --- reverts ---

// MV-RV-140: the raise refuses while the vault's claim still covers the unbooked loss.
rule rvMvTheRaiseRefusesWhileTheVaultClaimCoversTheLoss(env e) {
    setupMvRaiseSlice(_MetaVifiRaise.currencyAt(0));
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);

    _MetaVifiRaise.raise@withrevert(e);

    assert(residual <= vaultClaim => lastReverted, "a loss the vault claim covers stops the raise");
}
