// The alias and methods entries of the theta clock answers spec.

using ThetaClockLibAnswersHarness as _ThetaClockAnswers;

methods {
    function _ThetaClockAnswers.breachTime(uint256, uint256, uint256) external returns (uint256) envfree;
    function _ThetaClockAnswers.breachedAt() external returns (uint256) envfree;
    function _ThetaClockAnswers.since() external returns (uint256) envfree;
    function _ThetaClockAnswers.heldSince() external returns (uint256) envfree;
    function _ThetaClockAnswers.pausedFor() external returns (uint256) envfree;
    function _ThetaClockAnswers.pauseStartedAt() external returns (uint256) envfree;
    function _ThetaClockAnswers.below() external returns (bool) envfree;
}
