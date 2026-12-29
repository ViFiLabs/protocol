// The core's low-level venue read: each view it names answers from that view's ghosts, one answer per venue in a rule.

// The read is a staticcall a summary of the named view does not bind, so the read itself is summarized: whether a venue
// answers a named view, and with which word, is read off the scene's ghosts for that view.
methods {
    // UNSAFE: a venue answers a named view on every read in a rule, or on none
    // SAFE: one word per venue in a rule: no step of a scene loading this file writes a venue, and steps share a block
    function AycLib.readWord(address venue, bytes4 selector, uint256 readGas) internal returns (bool, uint256)
        => wfReadWordCVL(venue, selector);
}

// Never written, so two reads of one view of a venue agree within a rule on whether it answers.
persistent ghost mapping(address => mapping(bytes4 => bool)) ghostWfVenueAnswers;

persistent ghost mapping(address => uint256) ghostWfVenueValue;

persistent ghost mapping(address => uint256) ghostWfVenuePriceTime;

persistent ghost mapping(address => uint256) ghostWfVenuePrincipal;

function wfVenueValueCVL(address venue) returns uint256 {
    return ghostWfVenueValue[venue];
}

function wfVenuePriceTimeCVL(address venue) returns uint256 {
    return ghostWfVenuePriceTime[venue];
}

function wfVenuePrincipalCVL(address venue) returns uint256 {
    return ghostWfVenuePrincipal[venue];
}

function wfReadWordCVL(address venue, bytes4 selector) returns (bool, uint256) {
    bool freeAnswer;
    uint256 freeWord;
    bool answered;
    uint256 word;
    if (selector == to_bytes4(0xd3f6ed0f)) {
        // valuationInUSDC()
        answered = ghostWfVenueAnswers[venue][selector];
        word = wfVenueValueCVL(venue);
    } else if (selector == to_bytes4(0xb11c4eec)) {
        // priceUpdatedAt()
        answered = ghostWfVenueAnswers[venue][selector];
        word = wfVenuePriceTimeCVL(venue);
    } else if (selector == to_bytes4(0xba5d3078)) {
        // principal()
        answered = ghostWfVenueAnswers[venue][selector];
        word = wfVenuePrincipalCVL(venue);
    } else {
        // withdrawableNow() and any other view: a free answer on each call, as an unresolved read gives
        answered = freeAnswer;
        word = freeWord;
    }
    return (answered, answered ? word : 0);
}
