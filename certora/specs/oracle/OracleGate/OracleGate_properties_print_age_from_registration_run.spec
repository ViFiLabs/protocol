// Entry file for the print age rule from NGN's real registration; adds no rule. Own file: that start.

import "OracleGate_properties.spec";
import "setup/OracleGate_live_price_empty_store_definitions.spec";

// ==================== Definitions ====================

// OracleZk holds no request before the first bind, so none is asked for. It stands here because an override binds only
// in the spec a conf verifies.
override function setupOracleGateModels() {
}

// The rule's start: the registration on the client's NGN limits, the first bind, and one price signed at hour 0 and
// sent at hour 25, an hour past the 24 the limits allow and inside the staleness age of 72.
// UNSAFE: one currency from its registration, one price sent at hour 25; we lose every other start, age and limit
override function setupOracleGateValidState(env e) {
    env eStart;
    requireOgNgnNeverRegistered(eStart);
    requireOgNgnStoreEmpty();
    registerOgNgn(eStart);
    bindOgNgnRequestIntoTheEmptyStore(eStart);
    storeOgNgnFirstPrice(0);
    pinOgNgnBlock(e, 25);
    pinOgNgnCaller(eStart);
    pinOgNgnCaller(e);
}

// ==================== Properties ====================

// Runs the rule as written, from the one start above.
use rule hlOgAcceptedPrintWasSignedWithinThePrintAge;
