// The methods entry the fixed clock's twins read beyond the answers spec's: the saved total.

methods {
    function _ThetaClockAnswers.belowFor() external returns (uint256) envfree;
}

// The core's one immutable grace window, which it passes to every clock step: free, and nothing writes it.
persistent ghost uint256 ghostThetaGraceWindow;
