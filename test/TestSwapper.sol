// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {IVarqCallback} from "src/interfaces/IVarqCallback.sol";

/// @notice Test-only stand-in for a lock opener that trades VARQ. It unlocks the PoolManager, calls
/// `MetaVifi.expansion` or `contraction` inside its own lock, and pays the core in `varqCallback`
/// by plain transfer. `usdcToFiat` and `fiatToUsdc` keep the deleted `ViFiRouter`'s signatures, so
/// porting a test is a type swap; they add the ssAMM hop with `poolManager.swap` in the same lock.
/// @dev `expand` and `contract_` are the raw doors: they pass v4's signed `amountSpecified`
/// through unchanged and pay from this contract's own balance, so a test funds this contract first.
/// `expansion` and `contraction` are their exact-in shorthands, with the old core signatures.
contract TestSwapper is IUnlockCallback, IVarqCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    enum Op {
        Expand,
        Contract,
        UsdcToFiat,
        FiatToUsdc
    }

    error SlippageExceeded(uint256 out, uint256 minOut);
    error IncompleteFill(uint256 filled, uint256 requested);

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable core;

    constructor(address poolManager_, address core_) {
        poolManager = IPoolManager(poolManager_);
        core = MetaVifi(core_);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The raw doors                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function expand(bytes32 id, int256 amountSpecified, address recipient) public returns (uint256 ftOut) {
        ftOut = _unlock(Op.Expand, id, amountSpecified, recipient);
    }

    function contract_(bytes32 id, int256 amountSpecified, address recipient) public returns (uint256 usdcOut) {
        usdcOut = _unlock(Op.Contract, id, amountSpecified, recipient);
    }

    function expansion(bytes32 id, uint256 usdcIn, address to) external returns (uint256) {
        return expand(id, -int256(usdcIn), to);
    }

    function contraction(bytes32 id, uint256 ftIn, address to) external returns (uint256) {
        return contract_(id, -int256(ftIn), to);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The composed routes                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice USDC in from the caller, `id`'s fiat out to `to`: expansion, then the ssAMM hop.
    function usdcToFiat(bytes32 id, uint256 usdcIn, uint256 minFiatOut, address to) external returns (uint256 fiatOut) {
        core.usdc().safeTransferFrom(msg.sender, address(this), usdcIn);
        fiatOut = _unlock(Op.UsdcToFiat, id, -int256(usdcIn), address(this));
        if (fiatOut < minFiatOut) revert SlippageExceeded(fiatOut, minFiatOut);
        IERC20(core.currency(id).rwaFiat).safeTransfer(to, fiatOut);
    }

    /// @notice `id`'s fiat in from the caller, USDC out to `to`: the ssAMM hop, then contraction.
    function fiatToUsdc(bytes32 id, uint256 fiatIn, uint256 minUsdcOut, address to) external returns (uint256 usdcOut) {
        IERC20(core.currency(id).rwaFiat).safeTransferFrom(msg.sender, address(this), fiatIn);
        usdcOut = _unlock(Op.FiatToUsdc, id, -int256(fiatIn), to);
        if (usdcOut < minUsdcOut) revert SlippageExceeded(usdcOut, minUsdcOut);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Callbacks                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function unlockCallback(bytes calldata payload) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "TestSwapper: not the PoolManager");
        (Op op, bytes32 id, int256 amountSpecified, address recipient) =
            abi.decode(payload, (Op, bytes32, int256, address));
        uint256 out;
        if (op == Op.Expand) {
            (, out) = core.expansion(id, amountSpecified, recipient, "");
        } else if (op == Op.Contract) {
            (, out) = core.contraction(id, amountSpecified, recipient, "");
        } else if (op == Op.UsdcToFiat) {
            (, uint256 ftOut) = core.expansion(id, amountSpecified, address(this), "");
            MetaVifi.Currency memory c = core.currency(id);
            out = _swapSsamm(c.ssammKey, address(c.ft) < c.rwaFiat, -int256(ftOut));
        } else {
            MetaVifi.Currency memory c = core.currency(id);
            uint256 ftIn = _swapSsamm(c.ssammKey, c.rwaFiat < address(c.ft), amountSpecified);
            (, out) = core.contraction(id, -int256(ftIn), recipient, "");
        }
        return abi.encode(out);
    }

    /// @dev Pays the core by plain transfer from this contract's balance.
    function varqCallback(bytes32, address token, uint256 amountOwed, bytes calldata) external virtual {
        require(msg.sender == address(core), "TestSwapper: not the core");
        IERC20(token).safeTransfer(address(core), amountOwed);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Internals                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _unlock(Op op, bytes32 id, int256 amountSpecified, address recipient) internal returns (uint256) {
        return abi.decode(poolManager.unlock(abi.encode(op, id, amountSpecified, recipient)), (uint256));
    }

    /// @dev One exact-in ssAMM swap, settled and taken with the deleted `ViFiRouter`'s sign-driven
    /// `_settle`/`_take`, the specified leg asserted to have filled exactly. Returns what was taken.
    function _swapSsamm(PoolKey memory key, bool zeroForOne, int256 amountSpecified)
        internal
        returns (uint256 received)
    {
        uint160 limit = zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        poolManager.swap(
            key, SwapParams({zeroForOne: zeroForOne, amountSpecified: amountSpecified, sqrtPriceLimitX96: limit}), ""
        );
        uint256 paid = _settle(key.currency0) + _settle(key.currency1);
        received = _take(key.currency0) + _take(key.currency1);
        if (paid != uint256(-amountSpecified)) revert IncompleteFill(paid, uint256(-amountSpecified));
    }

    function _settle(V4Currency leg) internal returns (uint256 paid) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return 0;
        paid = uint256(-owed);
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), paid);
        poolManager.settle();
    }

    function _take(V4Currency leg) internal returns (uint256 received) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed <= 0) return 0;
        received = uint256(owed);
        poolManager.take(leg, address(this), received);
    }
}
