// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiRouter} from "src/interfaces/IViFiRouter.sol";
import {IMsgSender} from "src/interfaces/IMsgSender.sol";
import {ViFiRouterStorage} from "src/ViFiRouterStorage.sol";
import {BaseActionsRouter} from "src/base/BaseActionsRouter.sol";
import {DeltaResolver} from "src/base/DeltaResolver.sol";
import {BaseViFiQuoter} from "src/base/BaseViFiQuoter.sol";
import {Actions} from "src/libraries/Actions.sol";
import {Errors} from "src/utils/Errors.sol";

/*
__      __ _  ______  _   _____              _
\ \    / /(_)|  ____|(_) |  __ \            | |
 \ \  / /  _ | |__    _  | |__) |___   _   _ | |_  ___  _ __
  \ \/ /  | ||  __|  | | |  _  // _ \ | | | || __|/ _ \| '__|
   \  /   | || |     | | | | \ \ (_) || |_| || |_|  __/| |
    \/    |_||_|     |_| |_|  \_\___/  \__,_| \__|\___||_|
*/

/// @notice First-party ViFi action router and exact-input quoter.
/// @dev Persistent configuration and transient caller state live in
/// `ViFiRouterStorage`; the inherited bases share that one storage ancestor.
contract ViFiRouter is IViFiRouter, BaseActionsRouter, DeltaResolver, BaseViFiQuoter {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 Initializer ( for ViFiRouter )             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(IViFiCore _core, address _usdc) ViFiRouterStorage(_core, _usdc) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Plan execution                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiRouter
    /// @dev Records the caller for settlement, opens one core session, then clears it.
    function execute(bytes calldata unlockData, uint256 deadline) external {
        require(block.timestamp <= deadline, Errors.VFR__DeadlineExpired(deadline, block.timestamp));

        _setMsgSender(msg.sender);
        _executeActions(unlockData);
        _setMsgSender(address(0));
    }

    /// @dev Routes exact quote calldata by selector; all other callback data is
    /// decoded as `abi.encode(uint256[] actions, bytes[] params)`.
    function _unlockCallback(bytes calldata data)
        internal
        override(BaseActionsRouter, BaseViFiQuoter)
        returns (bytes memory)
    {
        bytes4 selector;
        if (data.length >= 4) {
            assembly ("memory-safe") {
                selector := calldataload(data.offset)
            }
        }
        if (selector == this._quoteExactInputSingle.selector) return BaseViFiQuoter._unlockCallback(data);
        return BaseActionsRouter._unlockCallback(data);
    }

    /// @dev Decodes the frozen tuple for one action and dispatches it. Primitive
    /// arms remain deliberate stubs until their corresponding core tickets land.
    function _handleAction(uint256 action, bytes memory p) internal override {
        if (action == Actions.EXPAND) {
            (bytes32 ccy, uint256 amountIn) = abi.decode(p, (bytes32, uint256));
            _expand(ccy, _mapInputAmount(amountIn, _usdcKey()));
        } else if (action == Actions.CONTRACT) {
            (bytes32 ccy, uint256 amountIn) = abi.decode(p, (bytes32, uint256));
            _contract(ccy, _mapInputAmount(amountIn, ccy));
        } else if (action == Actions.SWAP) {
            (bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amountIn) =
                abi.decode(p, (bytes32, bytes32, bool, uint256));
            bytes32 inputKey = synToRwa ? ccy : rwaKey(wrapper);
            _swap(ccy, wrapper, synToRwa, _mapInputAmount(amountIn, inputKey));
        } else if (action == Actions.MODIFY_LIQUIDITY) {
            (bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who) =
                abi.decode(p, (bytes32, bytes32, int256, address));
            _modifyLiquidity(ccy, wrapper, sharesDelta, who);
        } else if (action == Actions.CLAIM) {
            (bytes32 ccy, uint256 fiatAmount) = abi.decode(p, (bytes32, uint256));
            _claim(ccy, _mapInputAmount(fiatAmount, ccy));
        } else if (action == Actions.SETTLE_ALL) {
            (bytes32 key, uint256 maxAmount) = abi.decode(p, (bytes32, uint256));
            _settleAll(key, maxAmount, msgSender());
        } else if (action == Actions.TAKE_ALL) {
            (bytes32 key, address to, uint256 minAmount) = abi.decode(p, (bytes32, address, uint256));
            _takeAll(key, _mapRecipient(to), minAmount);
        } else {
            revert Errors.VFR__UnknownAction(action);
        }
    }

    // #30 supplies the external core wrapper over VARQ.expansion.
    function _expand(bytes32, uint256) internal virtual returns (BalanceDelta) {
        revert Errors.ViFi__NotImplemented();
    }

    // #35 supplies the contraction primitive.
    function _contract(bytes32, uint256) internal virtual returns (BalanceDelta) {
        revert Errors.ViFi__NotImplemented();
    }

    // #41 supplies the stable-swap primitive.
    function _swap(bytes32, bytes32, bool, uint256) internal virtual returns (BalanceDelta) {
        revert Errors.ViFi__NotImplemented();
    }

    // #43/#44 supply the signed liquidity primitive.
    function _modifyLiquidity(bytes32, bytes32, int256, address) internal virtual returns (BalanceDelta) {
        revert Errors.ViFi__NotImplemented();
    }

    // #54 supplies the terminated-currency claim primitive.
    function _claim(bytes32, uint256) internal virtual returns (BalanceDelta) {
        revert Errors.ViFi__NotImplemented();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Quote mode                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiRouter
    /// @dev Records the caller, opens a core session with exact self-call
    /// calldata, then catches the revert that rolls back and carries the quote.
    function quoteExactInputSingle(QuoteExactSingleParams calldata params)
        external
        returns (uint256 amountOut, uint256 gasEstimate)
    {
        _setMsgSender(msg.sender);

        // Exact calldata: 4-byte selector plus four static ABI words (132 bytes).
        try i_core.unlock(abi.encodeCall(this._quoteExactInputSingle, (params))) returns (bytes memory) {
            assert(false);
        } catch (bytes memory reason) {
            _setMsgSender(address(0));
            return _parseQuoteResult(reason);
        }
    }

    /// @dev Converts a typed quote into the same action code and frozen params
    /// tuple used by execution. `_quoteAction` returns the result by revert.
    /// @param params Currency, optional wrapper book, external/vFiat direction,
    ///        and exact native-domain input amount.
    function _quoteExactInputSingle(QuoteExactSingleParams calldata params) external selfOnly returns (bytes memory) {
        uint256 action;
        bytes memory actionParams;
        bytes32 outputKey;

        if (params.wrapper == bytes32(0)) {
            action = params.zeroForOne ? Actions.EXPAND : Actions.CONTRACT;
            actionParams = abi.encode(params.ccy, params.exactAmount);
            outputKey = params.zeroForOne ? params.ccy : _usdcKey();
        } else {
            // `_swap` uses synToRwa, the inverse of zeroForOne.
            action = Actions.SWAP;
            actionParams = abi.encode(params.ccy, params.wrapper, !params.zeroForOne, params.exactAmount);
            outputKey = params.zeroForOne ? params.ccy : rwaKey(params.wrapper);
        }

        return this._quoteAction(action, actionParams, outputKey);
    }

    /// @dev Runs the execution dispatcher, reads the positive output delta,
    /// and reverts it to guarantee rollback. The callback replaces zero gas.
    /// @param action ViFi action code selected from the typed quote request.
    /// @param actionParams Exact frozen params tuple for that action code.
    /// @param outputKey Full-width transient delta key of the quoted output leg.
    function _quoteAction(uint256 action, bytes calldata actionParams, bytes32 outputKey)
        external
        selfOnly
        returns (bytes memory)
    {
        _handleAction(action, actionParams);
        revert Errors.VFR__QuoteResult(_getFullCredit(outputKey), 0);
    }

    /// @dev Returns USDC's external-token delta key: its address left-padded
    /// to bytes32, with the high 96 bits zero.
    function _usdcKey() internal view returns (bytes32) {
        return bytes32(uint256(uint160(i_usdc)));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IMsgSender
    function msgSender() public view override(BaseActionsRouter, IMsgSender) returns (address) {
        return BaseActionsRouter.msgSender();
    }

    /// @inheritdoc IViFiRouter
    function core() external view returns (IViFiCore) {
        return i_core;
    }

    /// @inheritdoc IViFiRouter
    function usdc() external view returns (address) {
        return i_usdc;
    }
}
