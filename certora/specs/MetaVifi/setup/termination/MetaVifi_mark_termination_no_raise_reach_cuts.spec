// The one cut of the paused mark's reach: a path that enters the raise ends there.

methods {
    // SCOPE: a path that enters the raise ends there, so the witness is a mark that raises nothing
    function MetaVifi._raise() internal returns (uint256, uint256) => markWithoutRaiseCVL();
}

function markWithoutRaiseCVL() returns (uint256, uint256) {
    require(false, "SCOPE: a raise ends the path");
    return (0, 0);
}
