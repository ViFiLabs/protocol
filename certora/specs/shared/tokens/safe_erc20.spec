// ASSERT: SafeERC20 reverts a failed call, so the model prunes it
import "erc20.spec";

methods {
    function SafeERC20.safeTransfer(address token, address to, uint256 value) internal
        => safeTransferERC20CVL(token, calledContract, to, value);
    function SafeERC20.safeTransferFrom(address token, address from, address to, uint256 value) internal
        => safeTransferFromERC20CVL(token, calledContract, from, to, value);
    function SafeERC20.forceApprove(address token, address spender, uint256 value) internal
        => forceApproveERC20CVL(token, calledContract, spender, value);
}

function safeTransferERC20CVL(address token, address from, address to, uint256 amount) {
    require(transferERC20CVL(token, from, to, amount), "ASSERT: SafeERC20 reverts a failed transfer");
}

function safeTransferFromERC20CVL(address token, address spender, address from, address to, uint256 amount) {
    require(transferFromERC20CVL(token, spender, from, to, amount), "ASSERT: SafeERC20 reverts a failed pull transfer");
}

function forceApproveERC20CVL(address token, address owner, address spender, uint256 amount) {
    require(approveERC20CVL(token, owner, spender, amount), "ASSERT: SafeERC20 reverts a failed approval");
}
