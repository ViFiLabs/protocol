// Entry file for the pair's Guarantor functions, claims aside, five bodies per instance. Own file: its callWithId.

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
    uint256 z;
    address who;
    if (f.selector == sig:addLiquidity(bytes32, address, uint256, uint256, uint256).selector) {
        _MetaVifi.addLiquidity(e, id, who, x, y, z);
    } else if (f.selector == sig:requestRemoveLiquidity(bytes32, address, uint256).selector) {
        _MetaVifi.requestRemoveLiquidity(e, id, who, x);
    } else if (f.selector == sig:removeLiquidity(bytes32, address, uint256, uint256).selector) {
        _MetaVifi.removeLiquidity(e, id, who, x, y);
    } else if (f.selector == sig:claimBook(bytes32, address).selector) {
        _MetaVifi.claimBook(e, id, who);
    } else if (f.selector == sig:sweepssAMM(bytes32).selector) {
        _MetaVifi.sweepssAMM(e, id);
    } else {
        assert(false, "this run calls only the five Guarantor functions");
    }
}

// NOTE: The rule as written.
use rule vtMvDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat;
