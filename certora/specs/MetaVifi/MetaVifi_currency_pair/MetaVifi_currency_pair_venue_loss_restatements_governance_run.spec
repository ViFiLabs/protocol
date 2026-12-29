// Entry file for the pair's governance and clock functions, five bodies per instance. Own file: its callWithId.

import "MetaVifi_currency_pair_venue_loss_restatements.spec";
import "../setup/currency/MetaVifi_currency_pair_narrow_zeroing.spec";

// PROVER: of an unregistered id only the fiat token field is zeroed: a wider start than the scene's, less to build
override function setupMetaVifiCurrencyMode() {
    setupMetaVifiCurrencyPairModeNarrowZeroing();
}

// PROVER: only this run's functions, so each instance carries five bodies and not all eighteen
override function callWithId(env e, method f, bytes32 id) {
    uint256 x;
    uint256 y;
    bool isGlobal;
    if (f.selector == sig:cosignTermination(bytes32).selector) {
        _MetaVifi.cosignTermination(e, id);
    } else if (f.selector == sig:pause(bool, bytes32, uint256).selector) {
        _MetaVifi.pause(e, isGlobal, id, x);
    } else if (f.selector == sig:setAlphaBps(bytes32, uint256).selector) {
        _MetaVifi.setAlphaBps(e, id, x);
    } else if (f.selector == sig:setOtcFloors(bytes32, uint256, uint256).selector) {
        _MetaVifi.setOtcFloors(e, id, x, y);
    } else if (f.selector == sig:syncTheta(bytes32).selector) {
        _MetaVifi.syncTheta(e, id);
    } else {
        assert(false, "this run calls only the governance and clock functions");
    }
}

// NOTE: The rule as written.
use rule vtMvDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat;
