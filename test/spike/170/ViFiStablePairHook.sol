// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {StablePairHook} from "@stablepair/stable/StablePairHook.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StableFeeConfig} from "@stablepair/stable/interfaces/IStableFeeConfiguration.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @dev The one core call the extension makes, after every swap.
interface IThetaSyncSpike {
    function syncTheta(bytes32 id) external;
}

/// @title ViFiStablePairHook
/// @notice Spike for issue #170: Uniswap's StablePairHook with the ViFi extensions.
/// @dev `afterSwap` calls `syncTheta` for the issue #276 clock. `beforeAddLiquidity` admits only the
/// book, so the Guarantor book is the pool. Both flags are already in `BaseDynamicFeeHook`'s frozen
/// permission set, so the proxy address and the permission set stay Uniswap's. Pools start at 1:1
/// parity with the reference locked there, and the Curator (`CONFIG_MANAGER_ROLE`) tunes the fee
/// inside the bounds below. Upstream change: `initializePool` is `public virtual` and
/// `_updateFeeConfig` is `virtual`.
contract ViFiStablePairHook is StablePairHook {
    using PoolIdLibrary for PoolKey;

    error LiquidityNotFromBook(address sender);
    error FeeConfigOutOfBounds(uint24 k, uint24 optimalFeeE6, uint8 targetMultiplier);
    error NotParity(uint160 sqrtPriceX96, uint160 parity);
    error ReferenceLocked(uint160 referenceSqrtPriceX96);

    /// @notice Fastest fee decay: 0.70 in Q24, Uniswap's tested value
    uint24 public constant K_MIN = 11_744_051;
    /// @notice Slowest fee decay: 0.97 in Q24, so a full-drain fee falls under 1 bp in about 10 min on Base
    uint24 public constant K_MAX = 16_273_900;
    uint24 public constant OPTIMAL_FEE_E6_MIN = 1;
    /// @notice 1 bp, a tenth of the narrowest book range
    uint24 public constant OPTIMAL_FEE_E6_MAX = 100;
    /// @notice Keeps the fee floor at 2 x optimalFee at any distance from parity
    uint8 public constant TARGET_MULTIPLIER = 100;

    /// @custom:storage-location erc7201:vifi.storage.ViFiStablePairHook
    struct ViFiStorage {
        address book;
        address core;
        mapping(PoolId => bytes32) currencyOf;
    }

    /// @dev cast index-erc7201 "vifi.storage.ViFiStablePairHook"
    bytes32 private constant VIFI_STORAGE = 0x0382199a90f6643af1fa0da0c16b988a253070622d8540a3f579770792f83400;

    constructor(IPoolManager manager) StablePairHook(manager) {}

    /// @notice Names the book (the only liquidity provider) and the core (the theta sink)
    function setViFi(address book_, address core_) external onlyRole(DEFAULT_ADMIN_ROLE) {
        ViFiStorage storage $ = _vifi();
        $.book = book_;
        $.core = core_;
    }

    /// @notice Maps a pool to the currency whose theta it moves
    function bindCurrency(PoolKey calldata key, bytes32 id) external onlyRole(POOL_INITIALIZER_ROLE) {
        _vifi().currencyOf[key.toId()] = id;
    }

    function book() external view returns (address) {
        return _vifi().book;
    }

    /// @notice Starts a pool at 1:1 parity, with the reference price on parity too
    function initializePool(PoolKey calldata poolKey, uint160 sqrtPriceX96, StableFeeConfig calldata feeConfig)
        public
        override
        returns (int24)
    {
        uint160 parity = parityOf(poolKey);
        if (sqrtPriceX96 != parity) revert NotParity(sqrtPriceX96, parity);
        if (feeConfig.referenceSqrtPriceX96 != parity) revert NotParity(feeConfig.referenceSqrtPriceX96, parity);
        return super.initializePool(poolKey, sqrtPriceX96, feeConfig);
    }

    /// @notice The sqrt price of 1:1 value between the two tokens, adjusted for their decimals
    function parityOf(PoolKey calldata key) public view returns (uint160) {
        uint256 d0 = IERC20Metadata(Currency.unwrap(key.currency0)).decimals();
        uint256 d1 = IERC20Metadata(Currency.unwrap(key.currency1)).decimals();
        return uint160(Math.sqrt(Math.mulDiv(10 ** d1, 1 << 192, 10 ** d0)));
    }

    /// @dev Every fee write (`initializePool`, `updateFeeConfig`, `batchUpdateFeeConfig`) passes here.
    function _updateFeeConfig(PoolId poolId, StableFeeConfig calldata feeConfig) internal override {
        if (
            feeConfig.k < K_MIN || feeConfig.k > K_MAX || feeConfig.optimalFeeE6 < OPTIMAL_FEE_E6_MIN
                || feeConfig.optimalFeeE6 > OPTIMAL_FEE_E6_MAX || feeConfig.targetMultiplier != TARGET_MULTIPLIER
        ) revert FeeConfigOutOfBounds(feeConfig.k, feeConfig.optimalFeeE6, feeConfig.targetMultiplier);
        uint160 locked = _getStableFeeConfigurationStorage().feeConfig[poolId].referenceSqrtPriceX96;
        if (locked != 0 && feeConfig.referenceSqrtPriceX96 != locked) revert ReferenceLocked(locked);
        super._updateFeeConfig(poolId, feeConfig);
    }

    function _beforeAddLiquidity(address sender, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4)
    {
        if (sender != _vifi().book) revert LiquidityNotFromBook(sender);
        return IHooks.beforeAddLiquidity.selector;
    }

    function _afterSwap(address, PoolKey calldata key, SwapParams calldata, BalanceDelta, bytes calldata)
        internal
        override
        returns (bytes4, int128)
    {
        ViFiStorage storage $ = _vifi();
        bytes32 id = $.currencyOf[key.toId()];
        if (id != bytes32(0)) IThetaSyncSpike($.core).syncTheta(id);
        return (IHooks.afterSwap.selector, 0);
    }

    function _vifi() private pure returns (ViFiStorage storage $) {
        assembly ("memory-safe") {
            $.slot := VIFI_STORAGE
        }
    }
}
