// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Test-only stand-in for a v4 router that trades VARQ through the pools alone. It unlocks
/// the PoolManager and swaps the currency's VARQ pool (D107), and the ssAMM for the composed
/// routes, in one lock, with no call to the core and no callback of its own. `usdcToFiat` and
/// `fiatToUsdc` keep the deleted `ViFiRouter`'s signatures, so porting a test is a type swap.
/// @dev `expand` and `contract_` pass v4's signed `amountSpecified` through unchanged and pay from
/// this contract's own balance, so a test funds this contract first. Exact-in (negative) pays the
/// input before the swap; exact-out (positive) pays what the swap left owing after it. `expansion` and `contraction`
/// are their exact-in shorthands, with the old core signatures.
/// @dev IT PAYS THE INPUT BEFORE THE FIRST SWAP, as a Universal Router `SETTLE` before `SWAP` does.
/// The VARQ hook takes the core's input out of the PoolManager mid-swap, so paying first means the
/// PoolManager holds it whatever its balance of that token was.
contract TestSwapper is IUnlockCallback {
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
    MetaVifi internal immutable metaVifi;

    constructor(address poolManager_, address metaVifi_) {
        poolManager = IPoolManager(poolManager_);
        metaVifi = MetaVifi(metaVifi_);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The VARQ pool                        */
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

    /// @notice USDC in from the caller, `id`'s fiat out to `to`: the VARQ pool, then the ssAMM,
    /// in one lock. The FT between them is a PoolManager credit and never leaves it.
    function usdcToFiat(bytes32 id, uint256 usdcIn, uint256 minFiatOut, address to) external returns (uint256 fiatOut) {
        metaVifi.usdc().safeTransferFrom(msg.sender, address(this), usdcIn);
        fiatOut = _unlock(Op.UsdcToFiat, id, -int256(usdcIn), to);
        if (fiatOut < minFiatOut) revert SlippageExceeded(fiatOut, minFiatOut);
    }

    /// @notice `id`'s fiat in from the caller, USDC out to `to`: the ssAMM, then the VARQ pool.
    function fiatToUsdc(bytes32 id, uint256 fiatIn, uint256 minUsdcOut, address to) external returns (uint256 usdcOut) {
        IERC20(metaVifi.currency(id).rwaFiat).safeTransferFrom(msg.sender, address(this), fiatIn);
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
        DataTypes.Currency memory c = metaVifi.currency(id);
        address usdc = address(metaVifi.usdc());
        address ft = address(c.ft);
        uint256 out;
        if (op == Op.Expand) {
            _prepay(usdc, amountSpecified);
            out = _swap(c.varqKey, V4Currency.unwrap(c.varqKey.currency0) == usdc, amountSpecified);
            _settleOwed(usdc);
            _take(ft, recipient);
        } else if (op == Op.Contract) {
            _prepay(ft, amountSpecified);
            out = _swap(c.varqKey, V4Currency.unwrap(c.varqKey.currency0) == ft, amountSpecified);
            _settleOwed(ft);
            _take(usdc, recipient);
        } else if (op == Op.UsdcToFiat) {
            _prepay(usdc, amountSpecified);
            uint256 ftOut = _swap(c.varqKey, V4Currency.unwrap(c.varqKey.currency0) == usdc, amountSpecified);
            out = _swap(c.ssammKey, ft < c.rwaFiat, -int256(ftOut));
            _take(c.rwaFiat, recipient);
        } else {
            _prepay(c.rwaFiat, amountSpecified);
            uint256 ftIn = _swap(c.ssammKey, c.rwaFiat < ft, amountSpecified);
            out = _swap(c.varqKey, V4Currency.unwrap(c.varqKey.currency0) == ft, -int256(ftIn));
            _take(usdc, recipient);
        }
        return abi.encode(out);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Internals                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _unlock(Op op, bytes32 id, int256 amountSpecified, address recipient) internal returns (uint256) {
        return abi.decode(poolManager.unlock(abi.encode(op, id, amountSpecified, recipient)), (uint256));
    }

    /// @dev One swap, its specified leg asserted to have filled exactly when it is exact-in.
    /// Returns the output leg's amount off the swap's own delta; nothing is settled or taken.
    function _swap(PoolKey memory key, bool zeroForOne, int256 amountSpecified) internal returns (uint256 out) {
        uint160 limit = zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        BalanceDelta d = poolManager.swap(
            key, SwapParams({zeroForOne: zeroForOne, amountSpecified: amountSpecified, sqrtPriceLimitX96: limit}), ""
        );
        (int128 paid, int128 got) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        out = uint256(uint128(got));
        if (amountSpecified < 0 && uint256(uint128(-paid)) != uint256(-amountSpecified)) {
            revert IncompleteFill(uint256(uint128(-paid)), uint256(-amountSpecified));
        }
    }

    /// @dev Pays an exact-in input into the PoolManager before the swap that owes it.
    function _prepay(address token, int256 amountSpecified) internal {
        if (amountSpecified >= 0) return;
        poolManager.sync(V4Currency.wrap(token));
        IERC20(token).safeTransfer(address(poolManager), uint256(-amountSpecified));
        poolManager.settle();
    }

    /// @dev Pays whatever input the swap left owing: an exact-out swap's input is known only once
    /// it has run, so it is settled after, as a Universal Router `SETTLE_ALL` does.
    function _settleOwed(address token) internal {
        int256 owed = poolManager.currencyDelta(address(this), V4Currency.wrap(token));
        if (owed >= 0) return;
        poolManager.sync(V4Currency.wrap(token));
        IERC20(token).safeTransfer(address(poolManager), uint256(-owed));
        poolManager.settle();
    }

    function _take(address token, address to) internal {
        int256 owed = poolManager.currencyDelta(address(this), V4Currency.wrap(token));
        if (owed > 0) poolManager.take(V4Currency.wrap(token), to, uint256(owed));
    }
}

/// @notice Test-only caller of the core's own doors (D105): it unlocks the PoolManager, calls
/// `MetaVifi.expansion` or `contraction` directly inside its lock, and pays the core in
/// `varqCallback` by plain transfer. The core's callback contract is tested through it; routes go
/// through `TestSwapper` and the pool.
contract CoreCaller is IUnlockCallback, IVARQCallback {
    using SafeERC20 for IERC20;

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable metaVifi;

    constructor(address poolManager_, address metaVifi_) {
        poolManager = IPoolManager(poolManager_);
        metaVifi = MetaVifi(metaVifi_);
    }

    function expand(bytes32 id, int256 amountSpecified, address recipient) public returns (uint256 out) {
        (, out) = expandIO(id, amountSpecified, recipient);
    }

    function contract_(bytes32 id, int256 amountSpecified, address recipient) public returns (uint256 out) {
        (, out) = contractIO(id, amountSpecified, recipient);
    }

    /// @notice `expand` returning both legs, `(usdcIn, ftOut)`, for exact-out.
    function expandIO(bytes32 id, int256 amountSpecified, address recipient) public returns (uint256, uint256) {
        return abi.decode(poolManager.unlock(abi.encode(true, id, amountSpecified, recipient)), (uint256, uint256));
    }

    /// @notice `contract_` returning both legs, `(ftIn, usdcOut)`, for exact-out.
    function contractIO(bytes32 id, int256 amountSpecified, address recipient) public returns (uint256, uint256) {
        return abi.decode(poolManager.unlock(abi.encode(false, id, amountSpecified, recipient)), (uint256, uint256));
    }

    function unlockCallback(bytes calldata payload) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "CoreCaller: not the PoolManager");
        (bool expanding, bytes32 id, int256 amountSpecified, address recipient) =
            abi.decode(payload, (bool, bytes32, int256, address));
        uint256 amountIn;
        uint256 out;
        if (expanding) (amountIn, out) = metaVifi.expansion(id, amountSpecified, recipient, "");
        else (amountIn, out) = metaVifi.contraction(id, amountSpecified, recipient, "");
        return abi.encode(amountIn, out);
    }

    /// @dev Pays the core by plain transfer from this contract's balance.
    function varqCallback(bytes32, address token, uint256 amountOwed, bytes calldata) external virtual {
        require(msg.sender == address(metaVifi), "CoreCaller: not the core");
        IERC20(token).safeTransfer(address(metaVifi), amountOwed);
    }
}

/// @notice `CoreCaller` with a reentry probe: when armed, its `varqCallback` calls `target` with
/// `data` before it pays, and records what came back. The adversarial mock for the swap callback
/// boundary (2026-10-08 audit finding 1): the callback runs after a contraction has booked `S_U`
/// down and before it burns the R behind it.
contract ReentrantCoreCaller is CoreCaller {
    using SafeERC20 for IERC20;

    address public target;
    bytes public data;
    bool public reentered;
    bool public succeeded;
    bytes public returned;

    constructor(address poolManager_, address metaVifi_) CoreCaller(poolManager_, metaVifi_) {}

    function arm(address target_, bytes calldata data_) external {
        target = target_;
        data = data_;
        reentered = false;
    }

    function varqCallback(bytes32, address token, uint256 amountOwed, bytes calldata) external override {
        require(msg.sender == address(metaVifi), "ReentrantCoreCaller: not the core");
        if (target != address(0)) {
            address t = target;
            target = address(0);
            reentered = true;
            (succeeded, returned) = t.call(data);
        }
        IERC20(token).safeTransfer(address(metaVifi), amountOwed);
    }
}
