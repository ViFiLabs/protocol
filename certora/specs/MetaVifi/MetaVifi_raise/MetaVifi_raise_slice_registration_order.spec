// The order in which a raise closes currencies: registration order. Own file: it runs on the writing close.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_venues.spec";
import "../setup/depth/MetaVifi_raise_slice_registration_order_definitions.spec";

// --- high_level ---

// MV-HL-259a: a raise that closes a currency also closes every live currency registered before it.
rule hlMvARaiseClosesCurrenciesInRegistrationOrder(env e, uint256 first, uint256 second) {
    setupMvRaiseSliceTwoLiveInOrder(first, second);

    _MetaVifiRaise.raise(e);

    assert(ghostRaiseSliceClosedOf[_MetaVifiRaise.currencyAt(second)]
        => ghostRaiseSliceClosedOf[_MetaVifiRaise.currencyAt(first)],
        "no currency closes while a live one registered before it stays open");
}

// --- reachability ---

// MV-RC-280: a raise can close one currency and leave a later one live.
rule rcMvARaiseCanCloseOneCurrencyAndLeaveALaterOneLive(env e, uint256 first, uint256 second) {
    setupMvRaiseSliceTwoLiveInOrder(first, second);

    _MetaVifiRaise.raise(e);

    satisfy(ghostRaiseSliceClosedOf[_MetaVifiRaise.currencyAt(first)]
        && !ghostRaiseSliceClosedOf[_MetaVifiRaise.currencyAt(second)],
        "a raise closes the earlier currency and leaves the later one live");
}
