// Entry file for the pair's two depth functions, two bodies per instance. Own file: its callWithId.

import "MetaVifi_currency_pair_venue_loss_restatements.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";

// PROVER: of an unregistered id only the fiat token field is zeroed: a wider start than the scene's, less to build
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// PROVER: only this run's functions, so each instance carries two bodies and not all eighteen
override function callWithId(env e, method f, bytes32 id) {
    uint256 x;
    if (f.selector == sig:addDepth(bytes32, uint256).selector) {
        _MetaVifi.addDepth(e, id, x);
    } else if (f.selector == sig:removeDepth(bytes32, uint256).selector) {
        _MetaVifi.removeDepth(e, id, x);
    } else {
        assert(false, "this run calls only the two depth functions");
    }
}

// NOTE: The rule as written.
use rule vtMvDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat;
