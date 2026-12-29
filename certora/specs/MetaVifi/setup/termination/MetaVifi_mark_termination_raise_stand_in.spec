// The forced raise answered without its code, for a rule on the core's venue list alone.

methods {
    // SAFE: for the venue list alone; only a listing and a delisting write it (AycLib), and the raise calls neither
    function MetaVifi._raise() internal returns (uint256, uint256) => mvRaiseLeavesVenueListCVL();
}

// The raise's stand-in: it never refuses, writes nothing and returns free amounts.
function mvRaiseLeavesVenueListCVL() returns (uint256, uint256) {
    uint256 realized;
    uint256 unmet;
    return (realized, unmet);
}
