// A raise closes a currency only while the loss passes the vault's claim, on the core's own raise path.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_definitions.spec";

// --- high_level ---

// MV-HL-322: a raise closes a currency only while the unbooked loss passes the vault's claim.
// NOTE: The raise runs TerminationLib.raise as written, so its closing loop is the library's, not a harness copy.
rule hlMvARaiseClosesACurrencyOnlyPastTheVaultClaim(env e) {
    setupMvRaiseSlice(_MetaVifiRaise.currencyAt(0));
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifiRaise.impairmentResidual(e);
    ghostRaiseSliceClosed = false;

    _MetaVifiRaise.raise(e);

    assert(ghostRaiseSliceClosed => residual > vaultClaim, "a raise closes a currency only past the vault claim");
}

// --- reachability ---

// MV-RC-266: a raise can close a currency.
rule rcMvARaiseCanCloseACurrency(env e) {
    setupMvRaiseSlice(_MetaVifiRaise.currencyAt(0));
    ghostRaiseSliceClosed = false;

    _MetaVifiRaise.raise(e);

    satisfy(ghostRaiseSliceClosed, "a raise closes a currency");
}
