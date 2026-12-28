// The core's low-level venue read answered by the two venue stand-ins, for the rule on a venue whose read is trusted.

// The scene's shared dispatch lands the value read alone on the stand-ins; the price time and principal answer freely.
methods {
    // SAFE: each stand-in answers the three named views from its own storage, as its code does
    function AycLib.readWord(address venue, bytes4 selector, uint256 readGas) internal returns (bool, uint256)
        => mvStandInReadWordCVL(venue, selector);
}

// A stand-in's own answer to a named view at its present state; any other venue or view answers freely on each call.
function mvStandInReadWordCVL(address venue, bytes4 selector) returns (bool, uint256) {
    bool answered;
    uint256 word;
    if (venue == _AycVenueA) {
        uint256 s = _AycVenueA.stateCount();
        if (selector == to_bytes4(0xd3f6ed0f)) {
            // valuationInUSDC()
            require(answered == !_AycVenueA.refusesValuationAt(s) && word == _AycVenueA.valuationAt(s),
                "SAFE: the stand-in's own value read");
        } else if (selector == to_bytes4(0xb11c4eec)) {
            // priceUpdatedAt()
            require(answered == !_AycVenueA.refusesPriceUpdatedAtAt(s) && word == _AycVenueA.priceUpdatedAtAt(s),
                "SAFE: the stand-in's own price time");
        } else if (selector == to_bytes4(0xba5d3078)) {
            // principal()
            require(answered == !_AycVenueA.refusesPrincipalAt(s) && word == _AycVenueA.principalAt(s),
                "SAFE: the stand-in's own principal");
        }
    } else if (venue == _AycVenueB) {
        uint256 s = _AycVenueB.stateCount();
        if (selector == to_bytes4(0xd3f6ed0f)) {
            // valuationInUSDC()
            require(answered == !_AycVenueB.refusesValuationAt(s) && word == _AycVenueB.valuationAt(s),
                "SAFE: the stand-in's own value read");
        } else if (selector == to_bytes4(0xb11c4eec)) {
            // priceUpdatedAt()
            require(answered == !_AycVenueB.refusesPriceUpdatedAtAt(s) && word == _AycVenueB.priceUpdatedAtAt(s),
                "SAFE: the stand-in's own price time");
        } else if (selector == to_bytes4(0xba5d3078)) {
            // principal()
            require(answered == !_AycVenueB.refusesPrincipalAt(s) && word == _AycVenueB.principalAt(s),
                "SAFE: the stand-in's own principal");
        }
    }
    return (answered, answered ? word : 0);
}
