// The alias and methods entries of the MetaVifi theta clock slice spec.

using ThetaClockLibHarness as _ThetaClock;

methods {
    function _ThetaClock.breachTime(uint256, uint256, uint256) external returns (uint256) envfree;
    function _ThetaClock.due(uint256, uint256, uint256, uint256) external returns (bool) envfree;
    function _ThetaClock.breachedAt() external returns (uint256) envfree;
    function _ThetaClock.since() external returns (uint256) envfree;
    function _ThetaClock.belowFor() external returns (uint256) envfree;
    function _ThetaClock.pauseStartedAt() external returns (uint256) envfree;
    function _ThetaClock.below() external returns (bool) envfree;
}
