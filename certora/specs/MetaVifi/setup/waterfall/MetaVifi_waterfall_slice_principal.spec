// The venue principal read of the waterfall slice's mark, which compiles no venue: one answer per venue in each rule.

// Never written, so a venue answers every principal read in a rule alike: a loss step reads it once, a whole mark at
// most twice per venue (the snapshot's read of a stale venue, then the loss arm's).
methods {
    // SAFE: a free answer per venue reaches both sides: zero empties a venue with no live value, any other keeps it
    // SAFE: a refused read is caught as not empty, the post-state any nonzero answer gives, so no catch path is lost
    // SAFE: one answer serves a mark's two reads of a venue: its own principal, which no step of the mark moves
    function _.principal() external => wfVenuePrincipalCVL(calledContract) expect uint256 UNRESOLVED;
}

persistent ghost mapping(address => uint256) ghostWfVenuePrincipal;

function wfVenuePrincipalCVL(address venue) returns uint256 {
    return ghostWfVenuePrincipal[venue];
}
