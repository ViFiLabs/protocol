// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi, USDC_TO_WAD, EPSILON, BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {ViFiLensStorage} from "src/ViFiLensStorage.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/*
__      ___ ______ _   _
\ \    / (_)  ____(_) | |
 \ \  / / _| |__   _  | |     ___ _ __  ___
  \ \/ / | |  __| | | | |    / _ \ '_ \/ __|
   \  /  | | |    | | | |___|  __/ | | \__ \
    \/   |_|_|    |_| |______\___|_| |_|___/
*/

/// @notice The read lens: named getters over the core's public functions. Writes nothing and assumes no
/// storage layout.
contract ViFiLens is ViFiLensStorage, IViFiLens {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    uint256 private constant Q96 = 1 << 96;
    constructor(MetaVifi _core) ViFiLensStorage(_core) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  User facing Getter functions              */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiLens
    function core() external view returns (MetaVifi) {
        return i_core;
    }

    /// @inheritdoc IViFiLens
    function version() external pure returns (string memory) {
        return "1.0.0";
    }

    /// @inheritdoc IViFiLens
    function float() external view returns (uint256) {
        return i_core.aU();
    }

    /// @inheritdoc IViFiLens
    function unreservedFloat() external view returns (uint256) {
        uint256 payableFloat = i_core.maxDraw();
        return payableFloat > i_core.aResU() ? payableFloat - i_core.aResU() : 0;
    }

    /// @inheritdoc IViFiLens
    function bufferFloor() external view returns (uint256) {
        return floatBufferFloor();
    }

    /// @inheritdoc IViFiLens
    function floatBufferFloor() public view returns (uint256) {
        return i_core.navL() / BUFFER_FLOOR_DIVISOR;
    }

    /// @inheritdoc IViFiLens
    function books(bytes32 id)
        external
        view
        returns (uint256 sU, uint256 hU, uint256 qU, uint256 bU, uint256 zF, uint256 zR)
    {
        DataTypes.Currency memory c = i_core.currency(id);
        return (c.sU, c.hU, c.qU, c.bU, c.zF, c.zR);
    }

    /// @inheritdoc IViFiLens
    function eU(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        return c.sU + c.qU + c.bU + c.hU;
    }

    /// @inheritdoc IViFiLens
    function cU(bytes32 id) external view returns (uint256) {
        return _cU(i_core.currency(id));
    }

    /// @inheritdoc IViFiLens
    function oR(bytes32 id) external view returns (uint256) {
        return i_core.currency(id).rateSource.rate(id);
    }

    /// @inheritdoc IViFiLens
    function pR(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        if (c.terminated) revert MetaVifi.CurrencyTerminated(id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    /// @inheritdoc IViFiLens
    function rho(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        (uint160 sqrtPriceX96,,,) = i_core.poolManager().getSlot0(c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, Q96); // amount1 per amount0, WAD
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @inheritdoc IViFiLens
    function dMark(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        if (c.terminated) return c.lockedD;
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply()) + _rho(c);
    }

    /// @inheritdoc IViFiLens
    function rr(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (sR == 0) return type(uint256).max;
        return Math.mulDiv(c.sU, 1e18, sR);
    }

    /// @inheritdoc IViFiLens
    /// @dev Mirrors CoreLib.lambda, the rule a mint applies; change the two together.
    function lambda(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        if (c.terminated) revert MetaVifi.CurrencyTerminated(id);
        uint256 rate = c.rateSource.rate(id);
        if (rate == 0) revert MetaVifi.ReferenceRateZero();
        if (c.rateSource.isStale(id)) return 1e18;
        uint256 sR = c.rt.totalSupply();
        uint256 fr = Math.mulDiv(Math.mulDiv(c.ft.totalSupply(), 1e18, sR), 1e18, rate); // unclamped funding rate
        if (fr > 1e18 && _cU(c) * USDC_TO_WAD <= Math.mulDiv(sR, EPSILON, 1e18)) return 1e18;
        return fr;
    }

    /// @dev The escrow above the redemption-token supply, USDC 6 dp. Zero once terminated, since the escrow
    /// then holds the holders' claim; reverts with the core's own error if the escrow is short.
    function _cU(DataTypes.Currency memory c) private view returns (uint256) {
        if (c.terminated) return 0;
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (c.sU < sR) revert MetaVifi.HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }

    /// @dev The vpAMM spot price in fiat tokens per redemption token, WAD, from one slot0 read.
    function _rho(DataTypes.Currency memory c) private view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = i_core.poolManager().getSlot0(c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, Q96);
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @inheritdoc IViFiLens
    function isPausedGlobal() external view returns (bool) {
        return block.timestamp < i_core.pausedUntil();
    }

    /// @inheritdoc IViFiLens
    function isPaused(bytes32 id) external view returns (bool) {
        return block.timestamp < i_core.pausedUntil() || block.timestamp < i_core.pausedUntilOf(id);
    }
}
