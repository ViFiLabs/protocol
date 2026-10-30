// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";

/// @title StableBook
/// @notice Spike for issue #170: the Guarantor book as one v4 position per pool, owned by this contract,
/// with share accounting on top (R4).
/// @dev Spike only. It keeps shares, the tau lock and pro-rata removal. The range is centred on the tick
/// nearest the pool price, and its half-width is bounded. A seed that does not fit the range exactly is
/// never pulled: `add` takes only what the position needs, so the remainder stays with the payer. Collected swap fees stay idle here
/// and are reported, not distributed: production needs a fee-per-share index, like `rentPerShare`. `add`
/// trusts its caller to name the payer, which production would gate.
contract StableBook is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    error NotPoolManager();
    error AlreadyOpen();
    error CommitmentLocked(uint256 unlocksAt);
    error HalfWidthOutOfBounds(int24 halfWidth);

    /// @notice Shares locked at the zero address on the first deposit, as `SSAMM_MINIMUM_LIQUIDITY`
    uint256 public constant MINIMUM_SHARES = 1000;
    /// @notice Narrowest range in ticks (about +-0.1%): today's ssAMM prices
    int24 public constant MIN_HALF_WIDTH = 10;
    /// @notice Widest range in ticks (about +-0.5%): user price impact 5x today's
    int24 public constant MAX_HALF_WIDTH = 50;

    IPoolManager public immutable poolManager;
    uint256 public immutable commitmentLock;

    PoolKey public key;
    int24 public tickLower;
    int24 public tickUpper;

    uint256 public totalShares;
    mapping(address => uint256) public shares;
    mapping(address => uint256) public unlocksAt;

    /// @notice Swap fees collected into the book, token units
    uint256 public fees0;
    uint256 public fees1;

    constructor(IPoolManager pm, uint256 lock) {
        poolManager = pm;
        commitmentLock = lock;
    }

    /// @notice Binds the book to one initialised pool, with a range centred on the tick nearest its price
    function open(PoolKey calldata k, int24 halfWidth) external {
        if (address(key.hooks) != address(0)) revert AlreadyOpen();
        _checkHalfWidth(halfWidth);
        key = k;
        int24 center = _nearestTick();
        tickLower = center - halfWidth < TickMath.MIN_TICK ? TickMath.MIN_TICK : center - halfWidth;
        tickUpper = center + halfWidth > TickMath.MAX_TICK ? TickMath.MAX_TICK : center + halfWidth;
    }

    /// @notice Adds both legs from payer and credits shares to owner, locked for the commitment lock
    function add(address payer, address owner, uint256 amount0Max, uint256 amount1Max)
        external
        returns (uint256 minted, uint128 liquidity)
    {
        collect();
        (uint160 sqrtPrice,,,) = poolManager.getSlot0(key.toId());
        liquidity = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPrice,
            TickMath.getSqrtPriceAtTick(tickLower),
            TickMath.getSqrtPriceAtTick(tickUpper),
            amount0Max,
            amount1Max
        );
        uint128 before = positionLiquidity();
        _modify(int256(uint256(liquidity)), payer, address(0));

        if (totalShares == 0) {
            minted = uint256(liquidity) - MINIMUM_SHARES;
            shares[address(0)] = MINIMUM_SHARES;
            totalShares = MINIMUM_SHARES;
        } else {
            minted = uint256(liquidity) * totalShares / before;
        }
        shares[owner] += minted;
        totalShares += minted;
        unlocksAt[owner] = block.timestamp + commitmentLock;
    }

    /// @notice Burns owner's shares and pays the pro-rata slice of the position to `to`
    function remove(address owner, uint256 shareAmount, address to) external returns (uint256 out0, uint256 out1) {
        if (block.timestamp < unlocksAt[owner]) revert CommitmentLocked(unlocksAt[owner]);
        collect();
        uint256 liquidity = shareAmount * positionLiquidity() / totalShares;
        shares[owner] -= shareAmount;
        totalShares -= shareAmount;
        (out0, out1) = _modify(-int256(liquidity), address(0), to);
    }

    /// @notice Pulls the fees the position has earned into the book
    function collect() public {
        if (positionLiquidity() == 0) return;
        (uint256 f0, uint256 f1) = _modify(0, address(0), address(this));
        fees0 += f0;
        fees1 += f1;
    }

    /// @notice The position's two legs at the current price, token units, fees excluded
    function positionAmounts() public view returns (uint256 amount0, uint256 amount1) {
        (uint160 sqrtPrice,,,) = poolManager.getSlot0(key.toId());
        return LiquidityAmounts.getAmountsForLiquidity(
            sqrtPrice,
            TickMath.getSqrtPriceAtTick(tickLower),
            TickMath.getSqrtPriceAtTick(tickUpper),
            positionLiquidity()
        );
    }

    function positionLiquidity() public view returns (uint128 liquidity) {
        (liquidity,,) = poolManager.getPositionInfo(key.toId(), address(this), tickLower, tickUpper, bytes32(0));
    }

    function _checkHalfWidth(int24 halfWidth) internal pure virtual {
        if (halfWidth < MIN_HALF_WIDTH || halfWidth > MAX_HALF_WIDTH) revert HalfWidthOutOfBounds(halfWidth);
    }

    /// @dev Rounding down instead can put parity up to one tick off centre, which leaves a large part of
    /// one seed leg outside a 10-tick range.
    function _nearestTick() internal view returns (int24 tick) {
        (uint160 sqrtPrice,,,) = poolManager.getSlot0(key.toId());
        tick = TickMath.getTickAtSqrtPrice(sqrtPrice);
        if (TickMath.getSqrtPriceAtTick(tick + 1) - sqrtPrice < sqrtPrice - TickMath.getSqrtPriceAtTick(tick)) tick++;
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (int256 delta, address payer, address to) = abi.decode(data, (int256, address, address));
        (BalanceDelta callerDelta,) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: tickLower, tickUpper: tickUpper, liquidityDelta: delta, salt: bytes32(0)
            }),
            ""
        );
        uint256 got0 = _resolve(key.currency0, callerDelta.amount0(), payer, to);
        uint256 got1 = _resolve(key.currency1, callerDelta.amount1(), payer, to);
        return abi.encode(got0, got1);
    }

    function _modify(int256 delta, address payer, address to) internal returns (uint256 got0, uint256 got1) {
        return abi.decode(poolManager.unlock(abi.encode(delta, payer, to)), (uint256, uint256));
    }

    function _resolve(V4Currency leg, int128 amount, address payer, address to) internal returns (uint256 got) {
        if (amount < 0) {
            poolManager.sync(leg);
            IERC20(V4Currency.unwrap(leg)).transferFrom(payer, address(poolManager), uint256(int256(-amount)));
            poolManager.settle();
        } else if (amount > 0) {
            got = uint256(int256(amount));
            poolManager.take(leg, to, got);
        }
    }
}
