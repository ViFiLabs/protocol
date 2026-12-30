// Each currency a raise closes still finds the loss past the vault's claim. Own file: it runs on the writing close.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_close_writes_check_definitions.spec";
import "../setup/depth/MetaVifi_raise_slice_close_upgrade_surface.spec";

// --- high_level ---

// MV-HL-324: a raise closes each currency only while the unbooked loss still passes the vault's claim.
// NOTE: The closing loop and its check are TerminationLib's own; the run is its close alone, on the core's books.
rule hlMvARaiseClosesEachCurrencyOnlyWhileTheLossStillPassesTheClaim(env e) {
    setupMvRaiseSlice(_MetaVifiRaise.currencyAt(0));
    ghostRaiseSliceClosedCovered = false;

    _MetaVifiRaise.raise(e);

    assert(!ghostRaiseSliceClosedCovered, "no close of a raise begins while the vault claim covers the loss");
}

// --- reachability ---

// MV-RC-267: a raise can close two currencies.
rule rcMvARaiseCanCloseTwoCurrencies(env e) {
    bytes32 a = _MetaVifiRaise.currencyAt(0);
    bytes32 b = _MetaVifiRaise.currencyAt(1);
    setupMvRaiseSlice(a);
    require(a != b, "SCOPE: the registry's first two currencies, apart");
    ghostRaiseSliceClosedOf[a] = false;
    ghostRaiseSliceClosedOf[b] = false;

    _MetaVifiRaise.raise(e);

    satisfy(ghostRaiseSliceClosedOf[a] && ghostRaiseSliceClosedOf[b], "a raise closes two currencies");
}
