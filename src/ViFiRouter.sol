// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {QuoterRevert} from "v4-periphery/src/libraries/QuoterRevert.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IViFiRouter} from "src/interfaces/IViFiRouter.sol";
import {IMsgSender} from "src/interfaces/IMsgSender.sol";
import {ViFiRouterStorage} from "src/ViFiRouterStorage.sol";
import {BaseActionsRouter} from "src/base/BaseActionsRouter.sol";
import {DeltaResolver} from "src/base/DeltaResolver.sol";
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
/// Quote simulation carries its result with v4-periphery's `QuoterRevert`.
contract ViFiRouter is IViFiRouter, BaseActionsRouter, DeltaResolver {
    using QuoterRevert for *;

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

    /// @dev Quote handling is selected by the transient flag only
    /// `quoteExactInputSingle` sets, so every `execute` payload decodes as
    /// `abi.encode(uint256[] actions, bytes[] params)` and can never alias
    /// into the quote path.
    function _unlockCallback(bytes calldata data) internal override returns (bytes memory) {
        if (_inQuoteMode()) return _quoteUnlockCallback(data);
        return BaseActionsRouter._unlockCallback(data);
    }

    /// @dev Decodes the frozen tuple for one action and dispatches it. Primitive
    /// arms remain deliberate stubs until their corresponding core tickets land.
    function _handleAction(uint256 action, bytes memory p) internal override {
        if (action == Actions.EXPAND) {
            (bytes32 ccy, uint256 amountIn) = abi.decode(p, (bytes32, uint256));
            _expand(ccy, _mapTakeAmount(amountIn, i_usdcKey));
        } else if (action == Actions.CONTRACT) {
            (bytes32 ccy, uint256 amountIn) = abi.decode(p, (bytes32, uint256));
            _contract(ccy, _mapTakeAmount(amountIn, ccy));
        } else if (action == Actions.SWAP) {
            (bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amountIn) =
                abi.decode(p, (bytes32, bytes32, bool, uint256));
            bytes32 inputKey = synToRwa ? ccy : _toKey(_toAddress(wrapper));
            _swap(ccy, wrapper, synToRwa, _mapTakeAmount(amountIn, inputKey));
        } else if (action == Actions.MODIFY_LIQUIDITY) {
            (bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who) =
                abi.decode(p, (bytes32, bytes32, int256, address));
            _modifyLiquidity(ccy, wrapper, sharesDelta, who);
        } else if (action == Actions.CLAIM) {
            (bytes32 ccy, uint256 fiatAmount) = abi.decode(p, (bytes32, uint256));
            _claim(ccy, _mapTakeAmount(fiatAmount, ccy));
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

    /// @dev The core owns the ledger row and the delta pair; the router only
    /// hands it the plan's input and lets the settlement actions clear what it
    /// books. Still virtual, so a harness can observe the call.
    function _expand(bytes32 ccy, uint256 amountIn) internal virtual returns (BalanceDelta) {
        return i_core.expansion(ccy, amountIn);
    }

    /// @dev The core owns the exit row and the delta pair; the router only
    /// hands it the plan's input and lets the settlement actions clear what it
    /// books. Still virtual, so a harness can observe the call.
    function _contract(bytes32 ccy, uint256 amountIn) internal virtual returns (BalanceDelta) {
        return i_core.contraction(ccy, amountIn);
    }

    /// @dev The core owns the curve and the delta pair; the router only hands
    /// it the plan's input and lets the settlement actions clear what it books.
    /// Still virtual, so a harness can observe the call.
    function _swap(bytes32 ccy, bytes32 wrapper, bool synToRwa, uint256 amountIn)
        internal
        virtual
        returns (BalanceDelta)
    {
        return i_core.swap(ccy, wrapper, synToRwa, amountIn);
    }

    /// @dev #44 supplies the negative branch; the core rejects it until then.
    function _modifyLiquidity(bytes32 ccy, bytes32 wrapper, int256 sharesDelta, address who)
        internal
        virtual
        returns (BalanceDelta)
    {
        return i_core.modifyLiquidity(ccy, wrapper, sharesDelta, who);
    }

    // #54 supplies the terminated-currency claim primitive.
    function _claim(bytes32, uint256) internal virtual returns (BalanceDelta) {
        revert Errors.VFR__NotImplemented();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Quote mode                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiRouter
    /// @dev Records the caller, flags quote mode, and measures gas around the
    /// whole simulated core session, upstream V4Quoter's boundary.
    function quoteExactInputSingle(QuoteExactSingleParams calldata params)
        external
        returns (uint256 amountOut, uint256 gasEstimate)
    {
        _setMsgSender(msg.sender);
        _setQuoteMode(true);
        (uint256 action, bytes memory actionParams, bytes32 outputKey) = _mapQuote(params);

        uint256 gasBefore = gasleft();
        try i_core.unlock(abi.encode(action, actionParams, outputKey)) returns (bytes memory) {
            assert(false);
        } catch (bytes memory reason) {
            gasEstimate = gasBefore - gasleft();
            _setQuoteMode(false);
            _setMsgSender(address(0));
            amountOut = reason.parseQuoteAmount();
        }
    }

    /// @dev Maps a typed quote onto the action code, frozen params tuple, and
    /// output delta key that execution uses.
    function _mapQuote(QuoteExactSingleParams calldata params)
        internal
        view
        returns (uint256 action, bytes memory actionParams, bytes32 outputKey)
    {
        if (params.wrapper == bytes32(0)) {
            action = params.zeroForOne ? Actions.EXPAND : Actions.CONTRACT;
            actionParams = abi.encode(params.ccy, params.exactAmount);
            outputKey = params.zeroForOne ? params.ccy : i_usdcKey;
        } else {
            // `_swap` uses synToRwa, the inverse of zeroForOne.
            action = Actions.SWAP;
            actionParams = abi.encode(params.ccy, params.wrapper, !params.zeroForOne, params.exactAmount);
            outputKey = params.zeroForOne ? params.ccy : _toKey(_toAddress(params.wrapper));
        }
    }

    /// @dev Runs one action inside the open session, then reverts the positive
    /// output delta as the quote carrier so every simulated write rolls back.
    function _quoteUnlockCallback(bytes calldata data) internal returns (bytes memory) {
        (uint256 action, bytes memory actionParams, bytes32 outputKey) = abi.decode(data, (uint256, bytes, bytes32));
        _handleAction(action, actionParams);
        _getFullCredit(outputKey).revertQuote();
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
