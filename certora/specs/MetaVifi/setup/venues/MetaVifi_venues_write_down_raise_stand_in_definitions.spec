// The write-down's lighter scene: the raise it may end in answered by a recorder of its entry.

// Set once the core enters the raise.
persistent ghost bool ghostMvWriteDownRaiseEntered;

// SAFE: a write-down reaches the raise only after all its checks, and no rule here reads what the raise does
methods {
    function MetaVifi._raise() internal returns (uint256, uint256) => mvWriteDownRaiseCVL();
}

// The raise's stand-in: it never refuses, records the entry and returns free amounts.
function mvWriteDownRaiseCVL() returns (uint256, uint256) {
    ghostMvWriteDownRaiseEntered = true;
    uint256 realized;
    uint256 unmet;
    return (realized, unmet);
}
