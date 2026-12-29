// Entry file for the pair's hub and headroom functions, four bodies per instance. Own file: its callWithId.

import "MetaVifi_currency_pair_venue_loss_restatements.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";

// PROVER: of an unregistered id only the fiat token field is zeroed: a wider start than the scene's, less to build
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// PROVER: only this run's functions, so each instance carries four bodies and not all eighteen
override function callWithId(env e, method f, bytes32 id) {
    uint256 x;
    if (f.selector == sig:pushToHub(bytes32, uint256).selector) {
        _MetaVifi.pushToHub(e, id, x);
    } else if (f.selector == sig:pullFromHub(bytes32, uint256).selector) {
        _MetaVifi.pullFromHub(e, id, x);
    } else if (f.selector == sig:deployHubToHeadroom(bytes32, uint256).selector) {
        _MetaVifi.deployHubToHeadroom(e, id, x);
    } else if (f.selector == sig:convertExcessHeadroom(bytes32).selector) {
        _MetaVifi.convertExcessHeadroom(e, id);
    } else {
        assert(false, "this run calls only the hub and headroom functions");
    }
}

// NOTE: The rule as written.
use rule vtMvDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat;
