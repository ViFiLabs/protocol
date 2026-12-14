// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice A rate source that reports one configured rate, never stale and never pending
contract RateSourceStub {
    uint256 internal value;

    constructor(uint256 rate_) {
        value = rate_;
    }

    function rate(bytes32) external view returns (uint256) {
        return value;
    }

    function isStale(bytes32) external pure returns (bool) {
        return false;
    }

    function isPending(bytes32) external pure returns (bool) {
        return false;
    }
}

/// @notice An ssAMM hook stand-in with no Guarantor shares, so a fee goes whole to the vault
contract NoSharesStub {
    function totalShares() external pure returns (uint256) {
        return 0;
    }
}

/// @notice Holds the storage the OTC library takes and calls it as the core does, on a pool manager stand-in
/// @dev Test-only. Each seeded currency has stub tokens, so the protocol rate is fixed by the two supplies and
/// the vpAMM price by the hook stand-in's one configured price. Only the reverse entry and the observer are exposed
contract OtcLibHarness {
    IPoolManager internal immutable i_poolManager;

    // The library reads the core's float and registry by slot, so this layout mirrors the core's: the float at
    // slot 0, the registry mapping at slot 4 and the registry list at slot 5. A layout test pins the core's own
    uint256 internal aU;
    uint256[3] internal gap;
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;
    mapping(bytes32 => DataTypes.OtcState) internal otcOf;
    mapping(bytes32 => uint256) internal rentPerShare;

    constructor(address poolManager_) {
        i_poolManager = IPoolManager(poolManager_);
    }

    /// @dev Writes the registry entry and the two door prices. The fiat token is the higher currency of the
    /// vpAMM key, so the vpAMM price is the pool's price as configured, with no inversion
    function seed(
        bytes32 ccy,
        address ft,
        address rt,
        address rateSource,
        address hook,
        address vpammHook,
        uint256 gamma,
        uint256 hU,
        uint128 pFwd,
        uint128 pRev
    ) external {
        DataTypes.Currency storage c = currencies[ccy];
        c.ft = FT(ft);
        c.rt = RT(rt);
        c.rateSource = IRateSource(rateSource);
        c.ssammKey.hooks = IHooks(hook);
        c.vpammKey.hooks = IHooks(vpammHook);
        c.gamma = gamma;
        c.hU = hU;
        currencyIds.push(ccy);
        otcOf[ccy].pFwd = pFwd;
        otcOf[ccy].pRev = pRev;
    }

    function observe(bytes32 ccy) external {
        OtcLib.observe(i_poolManager, currencies, ccy);
    }

    function tryReverse(bytes32 ccy, uint256 fiatIn) external returns (uint256 filled, uint256 usdcOut) {
        return OtcLib.tryReverse(otcOf, rentPerShare, currencies, i_poolManager, ccy, fiatIn);
    }

    function snapshotOf(bytes32 ccy) external view returns (DataTypes.OtcSnapshot memory) {
        return OtcLib.snapshotOf(ccy);
    }

    /// @dev The street price as the observer reads it
    function street(bytes32 ccy) external view returns (uint256) {
        DataTypes.Currency storage c = currencies[ccy];
        return CoreLib.pR(c) + CoreLib.rho(i_poolManager, c);
    }
}
