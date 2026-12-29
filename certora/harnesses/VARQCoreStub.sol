// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {Currency} from "v4-core/src/types/Currency.sol";

// The issuance door the stub pays its output through, so the scene's token model books it.
interface IVARQCoreStubIssue {
    function mint(address to, uint256 amount) external;
}

// The PoolManager's sync, which the core calls right before it pays an output into the PoolManager.
interface IVARQCoreStubSync {
    function sync(Currency currency) external;
}

// Stands for the core at the hook's i_metaVifi. A swap door must call varqCallback back on its caller, which no CVL
// summary can do. Its fields are free in the scene's initial state, so every answer inside the core's sizing is
// explored: an exact input takes exactly abs(amount) and pays any output, an exact output delivers exactly amount
// and charges any input. The output is minted to the recipient, as the core issues it, so no answer is dropped for a
// balance the stub happens not to hold.
// UNSAFE: the real core sizes a swap as the stub does, an exact input is charged exactly abs(amount) and an exact
// output delivers exactly amount, unproven past VARQHook until the joint VARQHook and MetaVifi scene verifies it
contract VARQCoreStub {
    error ZeroAmount();

    // The core's bound factory, the only caller the hook admits to bind and initialize.
    address public factory;

    // The legs of the one currency the scene trades, named as the core names them.
    IERC20 public usdc;
    IERC20 public ft;

    // The PoolManager the core trades through; the hook names it as the recipient of every swap's output.
    address public poolManager;

    // The free leg of the next answer: the input charged on an exact output, the output paid on an exact input.
    uint256 public freeAmountIn;
    uint256 public freeAmountOut;

    // USDC in, FT out: the caller pays usdcIn in its callback, then the FT goes to recipient, in the core's order.
    function expansion(bytes32 id, int256 amount, address recipient, bytes calldata data)
        external
        returns (uint256 usdcIn, uint256 ftOut)
    {
        (usdcIn, ftOut) = _size(amount);
        IVARQCallback(msg.sender).varqCallback(id, address(usdc), usdcIn, data);
        _payOut(address(ft), recipient, ftOut);
    }

    // FT in, USDC out: the caller pays ftIn in its callback, then the USDC goes to recipient, in the core's order.
    function contraction(bytes32 id, int256 amount, address recipient, bytes calldata data)
        external
        returns (uint256 ftIn, uint256 usdcOut)
    {
        (ftIn, usdcOut) = _size(amount);
        IVARQCallback(msg.sender).varqCallback(id, address(ft), ftIn, data);
        _payOut(address(usdc), recipient, usdcOut);
    }

    // MetaVifi._payOut: an output paid into the PoolManager is preceded by a sync on its token, so the hook's
    // settle credits it; the stub mints where the core transfers.
    function _payOut(address token, address recipient, uint256 amount) internal {
        if (recipient == poolManager) IVARQCoreStubSync(recipient).sync(Currency.wrap(token));
        IVARQCoreStubIssue(token).mint(recipient, amount);
    }

    // The core's sizing: a negative amount is an exact input, a positive one an exact output, zero is refused.
    function _size(int256 amount) internal view returns (uint256 amountIn, uint256 amountOut) {
        if (amount == 0) revert ZeroAmount();
        if (amount < 0) {
            amountIn = uint256(-amount);
            amountOut = freeAmountOut;
        } else {
            amountIn = freeAmountIn;
            amountOut = uint256(amount);
        }
    }
}
