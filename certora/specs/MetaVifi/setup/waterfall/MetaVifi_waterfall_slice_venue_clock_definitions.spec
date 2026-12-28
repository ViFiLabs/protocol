// The time since each venue's last mark, which the waterfall slice's mark reads off a book of AycLib's own namespace.

methods {
    // SAFE: a mark stamps each listed venue once and reads no stamp again, so a free time per venue is all it can see
    function AycLib.stampMark(address venue) internal returns (uint256) => wfVenueElapsedCVL(venue);
}

// Seconds since the venue's last mark; free until a scene bounds it.
persistent ghost mapping(address => uint256) ghostWfVenueElapsed;

function wfVenueElapsedCVL(address venue) returns uint256 {
    return ghostWfVenueElapsed[venue];
}
