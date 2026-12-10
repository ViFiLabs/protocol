// The contract alias and methods entries of the MetaVifi rate slice spec, which imports this file.

// Own scene over the real CoreLib.pR; the currency's two tokens answer from the ERC20 model. No core, no door.
using CoreLibRateHarness as _CoreLibRate;

methods {
    function _CoreLibRate.pROf(bytes32) external returns (uint256) envfree;
    function _CoreLibRate.ftOf(bytes32) external returns (address) envfree;
    function _CoreLibRate.rtOf(bytes32) external returns (address) envfree;
}
