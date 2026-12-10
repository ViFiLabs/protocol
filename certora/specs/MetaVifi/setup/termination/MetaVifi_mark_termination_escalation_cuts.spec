// The mark escalation witness's one cut: the raise answered by a recorder of its entry.

// Set once a call enters the raise, unset at the witness's start.
ghost bool ghostMvRaiseEntered;

// UNSAFE: the raise never refuses, so the witness shows its entry only
methods {
    function MetaVifi._raise() internal returns (uint256, uint256) => raiseEnteredCVL();
}

// The raise's stand-in: it records the entry and returns free amounts.
function raiseEnteredCVL() returns (uint256, uint256) {
    ghostMvRaiseEntered = true;
    uint256 realized;
    uint256 unmet;
    return (realized, unmet);
}
