// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";

/// @notice The USDC <-> fiat round trip, as one `IVARQCallback` caller of the core's permissionless
/// `expansion` and `contraction` (D105). Each route opens ONE lock, calls the core inside it, pays
/// what the core asks for in `varqCallback`, makes the ssAMM hop, and checks the route's minimum on
/// the final output.
/// @dev SCAFFOLDING, REMOVED IN PART 5 OF THE #214 STACK. It keeps the public ABI the deployed
/// router has (`usdcToFiat`, `fiatToUsdc`) so the system stays usable end to end until the VARQ
/// pool lets a stock v4 router make the same trip. It holds no privilege: the core never names it,
/// and any other contract implementing `IVARQCallback` reaches the same two doors.
/// @dev THE vpAMM SWAP IS THE CORE'S, NOT THIS CONTRACT'S. The core swaps the vpAMM itself inside
/// this contract's lock (`VARQLib`), and the vpAMM door (D108) admits only the core, so the only
/// pool this contract swaps is the ssAMM.
/// @dev R never reaches this contract. It moves only between the pool and the core's parked book,
/// inside the core's own calls (`core-maths.md:87`, `:150`).
contract ViFiRouter is IUnlockCallback, IVARQCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    error NotMetaVifi();
    error NotPoolManager();
    error IncompleteFill(uint256 filled, uint256 requested);
    error ZeroMetaVifi();
    error SlippageExceeded(uint256 out, uint256 minOut);
    error ZeroAmountIn();
    error ZeroRecipient();

    IPoolManager internal immutable poolManager;

    /// @notice The core this router trades against: the only address `varqCallback` pays.
    address internal immutable metaVifi;

    /// @dev `metaVifi_` is guarded because `varqCallback` admits only it, so a zero binding would
    /// make every route revert. `poolManager_` gates nothing; a wrong value fails loudly on the first
    /// unlock.
    constructor(address poolManager_, address metaVifi_) {
        if (metaVifi_ == address(0)) revert ZeroMetaVifi();
        poolManager = IPoolManager(poolManager_);
        metaVifi = metaVifi_;
    }

    /// @notice The entry leg: USDC in from the caller, `id`'s fiat (`rwaFiat`) out to `to`.
    /// Canon's P1 entry (`expansion`) mints and forward-swaps to FT, then the ssAMM hop sells that
    /// FT for `rwaFiat`. Permissionless.
    /// @dev `expansion` pays its FT to this contract, which sells it on the ssAMM in the same lock,
    /// so the route's only slippage floor is `minFiatOut`, checked on the final output.
    /// @dev A zero `usdcIn` or `to` is refused by name up front, before the pull.
    function usdcToFiat(bytes32 id, uint256 usdcIn, uint256 minFiatOut, address to) external returns (uint256 fiatOut) {
        if (usdcIn == 0) revert ZeroAmountIn();
        if (to == address(0)) revert ZeroRecipient();
        MetaVifi(metaVifi).usdc().safeTransferFrom(msg.sender, address(this), usdcIn);
        fiatOut = abi.decode(poolManager.unlock(abi.encode(true, id, usdcIn)), (uint256));
        if (fiatOut < minFiatOut) revert SlippageExceeded(fiatOut, minFiatOut);
        IERC20(MetaVifi(metaVifi).currency(id).rwaFiat).safeTransfer(to, fiatOut);
    }

    /// @notice The exit leg: `id`'s fiat in from the caller, USDC out to `to`. The ssAMM hop sells
    /// the fiat for FT, then canon's P2 exit (`contraction`) redeems it and pays `to` directly.
    /// Permissionless.
    /// @dev `contraction` pays the USDC straight to `to`, so the minimum is checked on its return.
    /// Any exit leftover sweeps to `Z_F` (D111), so no FT comes back.
    /// @dev A zero `fiatIn` or `to` is refused by name up front, before the pull.
    function fiatToUsdc(bytes32 id, uint256 fiatIn, uint256 minUsdcOut, address to) external returns (uint256 usdcOut) {
        if (fiatIn == 0) revert ZeroAmountIn();
        if (to == address(0)) revert ZeroRecipient();
        IERC20(MetaVifi(metaVifi).currency(id).rwaFiat).safeTransferFrom(msg.sender, address(this), fiatIn);
        usdcOut = abi.decode(poolManager.unlock(abi.encode(false, id, fiatIn, to)), (uint256));
        if (usdcOut < minUsdcOut) revert SlippageExceeded(usdcOut, minUsdcOut);
    }

    /// @notice v4's lock callback: runs one route inside the lock `usdcToFiat` or `fiatToUsdc`
    /// opened, and squares every delta before the lock closes.
    /// @dev Only the PoolManager may call it, and v4 calls it only on the address that unlocked, so
    /// the payload is always one this contract encoded.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        bool entry = abi.decode(data[:32], (bool));
        uint256 out;
        if (entry) {
            (, bytes32 id, uint256 usdcIn) = abi.decode(data, (bool, bytes32, uint256));
            // forge-lint: disable-next-line(unsafe-typecast) , usdcIn is a USDC amount, orders of magnitude under type(int256).max
            (, uint256 ftOut) = MetaVifi(metaVifi).expansion(id, -int256(usdcIn), address(this), "");
            MetaVifi.Currency memory c = MetaVifi(metaVifi).currency(id);
            // forge-lint: disable-next-line(unsafe-typecast) , ftOut is an 18-dp token amount the core just paid
            out = _swapSsamm(c.ssammKey, address(c.ft) < c.rwaFiat, -int256(ftOut));
        } else {
            (, bytes32 id, uint256 fiatIn, address to) = abi.decode(data, (bool, bytes32, uint256, address));
            MetaVifi.Currency memory c = MetaVifi(metaVifi).currency(id);
            // forge-lint: disable-next-line(unsafe-typecast) , fiatIn is bounded by MAX_SWAP_AMOUNT inside ssAMMHook
            uint256 ftIn = _swapSsamm(c.ssammKey, c.rwaFiat < address(c.ft), -int256(fiatIn));
            // forge-lint: disable-next-line(unsafe-typecast) , ftIn is what the ssAMM just paid
            (, out) = MetaVifi(metaVifi).contraction(id, -int256(ftIn), to, "");
        }
        return abi.encode(out);
    }

    /// @notice Pays the core what it asked for, by plain transfer from this contract's balance: the
    /// USDC this contract pulled on the entry leg, the FT the ssAMM paid it on the exit leg.
    /// @dev Only the core may call it. A call from anyone else would spend this contract's balance
    /// mid-route.
    function varqCallback(bytes32, address token, uint256 amountOwed, bytes calldata) external {
        if (msg.sender != metaVifi) revert NotMetaVifi();
        IERC20(token).safeTransfer(metaVifi, amountOwed);
    }

    /// @dev One exact-in ssAMM swap, settled from and taken to this contract. Returns what was
    /// taken. It asserts the specified leg filled exactly, as the core's vpAMM legs do.
    /// @dev The price limit is the widest valid bound, not slippage control: the ssAMM hook prices
    /// the swap itself (`ssAMMHook.beforeSwap`), and the route's bound is its own minimum.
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
        // forge-lint: disable-next-line(unsafe-typecast) , amountSpecified is negative on every call site
        uint256 requested = uint256(-amountSpecified);
        if (paid != requested) revert IncompleteFill(paid, requested);
    }

    /// @dev Pays whatever the swap left owing on one leg from this contract's balance. A leg the
    /// swap did not touch answers zero and is skipped.
    function _settle(V4Currency leg) internal returns (uint256 paid) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return 0;
        // forge-lint: disable-next-line(unsafe-typecast) , owed is strictly negative here
        paid = uint256(-owed);
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), paid);
        poolManager.settle();
    }

    /// @dev Takes whatever the swap left owed on one leg to this contract.
    function _take(V4Currency leg) internal returns (uint256 received) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed <= 0) return 0;
        // forge-lint: disable-next-line(unsafe-typecast) , owed is strictly positive here
        received = uint256(owed);
        poolManager.take(leg, address(this), received);
    }
}
