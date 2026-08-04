// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BalanceDelta, BalanceDeltaLibrary} from "v4-core/src/types/BalanceDelta.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";

/// @notice Records decoded action arguments without invoking unfinished primitives.
/// @dev Used to freeze the action-code-to-parameter-tuple wire format.
contract DecodeRouterHarness is ViFiRouter {
    bytes32 public lastCcy;
    bytes32 public lastWrapper;
    bytes32 public lastKey;
    bool public lastDirection;
    uint256 public lastAmount;
    int256 public lastSharesDelta;
    address public lastAddress;

    constructor(IViFiCore core, address usdc) ViFiRouter(core, usdc) {}

    function _expand(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastCcy = ccy;
        lastAmount = amount;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _contract(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastCcy = ccy;
        lastAmount = amount;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _swap(bytes32 ccy, bytes32 wrapper, bool direction, uint256 amount)
        internal
        override
        returns (BalanceDelta)
    {
        lastCcy = ccy;
        lastWrapper = wrapper;
        lastDirection = direction;
        lastAmount = amount;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _modifyLiquidity(bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who)
        internal
        override
        returns (BalanceDelta)
    {
        lastCcy = ccy;
        lastWrapper = wrapper;
        lastSharesDelta = sharesDelta;
        lastAddress = who;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _claim(bytes32 ccy, uint256 amount) internal override returns (BalanceDelta) {
        lastCcy = ccy;
        lastAmount = amount;
        return BalanceDeltaLibrary.ZERO_DELTA;
    }

    function _settleAll(bytes32 key, uint256 maxAmount, address payer) internal override {
        lastKey = key;
        lastAmount = maxAmount;
        lastAddress = payer;
    }

    function _takeAll(bytes32 key, address recipient, uint256 minAmount) internal override {
        lastKey = key;
        lastAmount = minAmount;
        lastAddress = recipient;
    }
}
