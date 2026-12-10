// The contract alias, methods entries and helper function of the MetaVifi depth slice rate and headroom spec, which
// imports this file.

// The depth slice's scene over its subclass harness, which adds the escrow read; no core setup.
using AirlockLibDepthEscrowHarness as _AirlockDepthEscrow;

methods {
    function _AirlockDepthEscrow.removeDepth(bytes32, uint256) external returns (uint256, uint256);
    function _AirlockDepthEscrow.fiatTokenOf(bytes32) external returns (address) envfree;
    function _AirlockDepthEscrow.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _AirlockDepthEscrow.escrowOf(bytes32) external returns (uint256) envfree;
}

// A redemption token's 18 decimals over USDC's 6: the wei of one token per raw USDC unit of escrow.
definition USDC_TO_WAD_DEPTH_CVL() returns mathint = 1000000000000;

// The headroom as CoreLib.headroom reads it: the escrow less the redemption supply in raw USDC units, rounded down.
function mvDepthHeadroom(bytes32 id) returns mathint {
    address rt = _AirlockDepthEscrow.redemptionTokenOf(id);
    return _AirlockDepthEscrow.escrowOf(id) - ghostERC20TotalSupply256[rt] / USDC_TO_WAD_DEPTH_CVL();
}
