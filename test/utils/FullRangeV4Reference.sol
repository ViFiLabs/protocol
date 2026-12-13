// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {PoolManager} from "v4-core/src/PoolManager.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {IFullRangeV4Reference} from "test/utils/IFullRangeV4Reference.sol";

/// @notice Test-only. The real v4 PoolManager under a name a test can deploy by artifact,
/// since a 0.8.30 file cannot import the 0.8.26 PoolManager
/// @dev Its protocol fee owner is the zero address, so no one can ever set a protocol fee
contract ReferencePoolManager is PoolManager {
    constructor() PoolManager(address(0)) {}
}

/// @notice Test-only. A token anyone can mint, for the reference pool's two legs
contract ReferenceToken is ERC20 {
    constructor() ERC20("Reference", "REF") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @notice Test-only. A hookless, fee-0, full-range v4 pool on a real PoolManager: the pool the vpAMM used to
/// be, kept as the reference its replacement is measured against
/// @dev Compiles under 0.8.26, because it names the concrete PoolManager. A 0.8.30 test deploys a
/// ReferencePoolManager and this contract by artifact, and calls it through IFullRangeV4Reference
/// @dev A quote runs the swap inside an unlock and reverts with its result, so it never changes the pool
contract FullRangeV4Reference is IFullRangeV4Reference, IUnlockCallback {
    using SafeERC20 for ReferenceToken;
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;
    using SafeCast for uint256;

    enum Op {
        Seed,
        Swap
    }

    error NotPoolManager();
    error AlreadySeeded();
    error QuoteResult(uint256 amount);

    int24 internal constant TICK_SPACING = 60;

    IPoolManager internal immutable poolManager;
    ReferenceToken internal immutable ref0;
    ReferenceToken internal immutable ref1;
    uint160 internal immutable startSqrtPriceX96;
    PoolKey internal key;
    PoolId internal poolId;
    bool internal seeded;

    constructor(IPoolManager _poolManager, uint160 _sqrtPriceX96) {
        poolManager = _poolManager;
        startSqrtPriceX96 = _sqrtPriceX96;
        ReferenceToken a = new ReferenceToken();
        ReferenceToken b = new ReferenceToken();
        (ref0, ref1) = address(a) < address(b) ? (a, b) : (b, a);
        key = PoolKey({
            currency0: Currency.wrap(address(ref0)),
            currency1: Currency.wrap(address(ref1)),
            fee: 0,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(0))
        });
        poolId = key.toId();
        _poolManager.initialize(key, _sqrtPriceX96);
    }

    /// @inheritdoc IFullRangeV4Reference
    function seed(uint256 offer0, uint256 offer1) external returns (uint128 liq, uint256 paid0, uint256 paid1) {
        if (seeded) revert AlreadySeeded();
        seeded = true;
        liq = LiquidityAmounts.getLiquidityForAmounts(
            startSqrtPriceX96,
            TickMath.getSqrtPriceAtTick(TickMath.minUsableTick(TICK_SPACING)),
            TickMath.getSqrtPriceAtTick(TickMath.maxUsableTick(TICK_SPACING)),
            offer0,
            offer1
        );
        bytes memory result = poolManager.unlock(abi.encode(Op.Seed, false, int256(uint256(liq)), true));
        (paid0, paid1) = abi.decode(result, (uint256, uint256));
    }

    /// @inheritdoc IFullRangeV4Reference
    function quoteExactIn(bool zeroForOne, uint256 amountIn) external returns (uint256 amountOut) {
        return _quote(zeroForOne, -amountIn.toInt256());
    }

    /// @inheritdoc IFullRangeV4Reference
    function quoteExactOut(bool zeroForOne, uint256 amountOut) external returns (uint256 amountIn) {
        return _quote(zeroForOne, amountOut.toInt256());
    }

    /// @inheritdoc IFullRangeV4Reference
    function swapExactIn(bool zeroForOne, uint256 amountIn) external returns (uint256 amountOut) {
        (, amountOut) = _swap(zeroForOne, -amountIn.toInt256());
    }

    /// @inheritdoc IFullRangeV4Reference
    function swapExactOut(bool zeroForOne, uint256 amountOut) external returns (uint256 amountIn) {
        (amountIn,) = _swap(zeroForOne, amountOut.toInt256());
    }

    /// @inheritdoc IUnlockCallback
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (Op op, bool zeroForOne, int256 amount, bool commit) = abi.decode(data, (Op, bool, int256, bool));
        if (op == Op.Seed) return _seedInLock(amount);
        return _swapInLock(zeroForOne, amount, commit);
    }

    /// @inheritdoc IFullRangeV4Reference
    function token0() external view returns (address) {
        return address(ref0);
    }

    /// @inheritdoc IFullRangeV4Reference
    function token1() external view returns (address) {
        return address(ref1);
    }

    /// @inheritdoc IFullRangeV4Reference
    function sqrtPriceX96() public view returns (uint160 sqrtP) {
        (sqrtP,,,) = poolManager.getSlot0(poolId);
    }

    /// @inheritdoc IFullRangeV4Reference
    function liquidity() public view returns (uint128) {
        return poolManager.getLiquidity(poolId);
    }

    /// @inheritdoc IFullRangeV4Reference
    function virtualReserves() external view returns (uint256 x0, uint256 y1) {
        uint256 sqrtP = sqrtPriceX96();
        uint256 liq = liquidity();
        x0 = (liq << 96) / sqrtP;
        y1 = (liq * sqrtP) >> 96;
    }

    function _seedInLock(int256 liquidityDelta) private returns (bytes memory) {
        (BalanceDelta delta,) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: TickMath.minUsableTick(TICK_SPACING),
                tickUpper: TickMath.maxUsableTick(TICK_SPACING),
                liquidityDelta: liquidityDelta,
                salt: bytes32(0)
            }),
            ""
        );
        uint256 paid0 = uint256(uint128(-delta.amount0()));
        uint256 paid1 = uint256(uint128(-delta.amount1()));
        _pay(ref0, paid0);
        _pay(ref1, paid1);
        return abi.encode(paid0, paid1);
    }

    function _swapInLock(bool zeroForOne, int256 amountSpecified, bool commit) private returns (bytes memory) {
        BalanceDelta delta = poolManager.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        (int128 inLeg, int128 outLeg) =
            zeroForOne ? (delta.amount0(), delta.amount1()) : (delta.amount1(), delta.amount0());
        uint256 amountIn = uint256(uint128(-inLeg));
        uint256 amountOut = uint256(uint128(outLeg));
        if (!commit) revert QuoteResult(amountSpecified < 0 ? amountOut : amountIn);

        (ReferenceToken tokenIn, ReferenceToken tokenOut) = zeroForOne ? (ref0, ref1) : (ref1, ref0);
        _pay(tokenIn, amountIn);
        poolManager.take(Currency.wrap(address(tokenOut)), address(this), amountOut);
        return abi.encode(amountIn, amountOut);
    }

    function _swap(bool zeroForOne, int256 amountSpecified) private returns (uint256 amountIn, uint256 amountOut) {
        bytes memory result = poolManager.unlock(abi.encode(Op.Swap, zeroForOne, amountSpecified, true));
        (amountIn, amountOut) = abi.decode(result, (uint256, uint256));
    }

    function _quote(bool zeroForOne, int256 amountSpecified) private returns (uint256 amount) {
        try poolManager.unlock(abi.encode(Op.Swap, zeroForOne, amountSpecified, false)) {
            revert("quote did not revert");
        } catch (bytes memory reason) {
            if (reason.length != 36 || bytes4(reason) != QuoteResult.selector) {
                assembly ("memory-safe") {
                    revert(add(reason, 32), mload(reason))
                }
            }
            assembly ("memory-safe") {
                amount := mload(add(reason, 36))
            }
        }
    }

    /// @dev Mints amount of token to this contract and settles it to the PoolManager
    function _pay(ReferenceToken token, uint256 amount) private {
        if (amount == 0) return;
        token.mint(address(this), amount);
        poolManager.sync(Currency.wrap(address(token)));
        token.safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }
}
