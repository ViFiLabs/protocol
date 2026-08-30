// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ViFiCore} from "src/ViFiCore.sol";
import {Valuations} from "src/libraries/Valuations.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Test-only core-shaped harness for NAV storage and internal
/// valuation seams. Kept separate from LockHarness so NAV-only selectors do
/// not contaminate the lock, delta, and clearing gas baselines.
contract NavHarness is ViFiCore {
    struct VfeNavState {
        uint256 sU;
        uint256 sR;
        uint256 sF;
        uint256 xR;
        uint256 yF;
        uint256 wF;
        uint256 wTknF;
        uint256 zF;
        uint256 zR;
        uint256 eU;
        uint256 qU;
        uint256 bU;
        uint256 hU;
    }

    // USDC is a non-zero placeholder: this harness never books an external leg.
    constructor() ViFiCore(address(1), address(2)) {}

    /// @dev NAV-only registry seam for valuation vectors that construct
    /// arbitrary multi-currency states rather than a production genesis.
    function appendCurrencyId(bytes32 ccy) external {
        _coreStorage().currencyIds.push(ccy);
    }

    function seedFloat(uint256 amount) external {
        _coreStorage().aU = Dollars.wrap(amount);
    }

    function seedManagerTreasury(uint256 amount) external {
        _coreStorage().tU = Dollars.wrap(amount);
    }

    function seedAycBalance(address adapter, uint256 amount) external {
        _coreStorage().ayc[adapter].balance = Dollars.wrap(amount);
    }

    function seedVfeNav(bytes32 ccy, VfeNavState calldata state) external {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        vfe.sU = Dollars.wrap(state.sU);
        vfe.sR = state.sR;
        vfe.sF = Fiat.wrap(state.sF);
        vfe.xR = state.xR;
        vfe.yF = Fiat.wrap(state.yF);
        vfe.wF = Fiat.wrap(state.wF);
        vfe.wTknF = Fiat.wrap(state.wTknF);
        vfe.zF = Fiat.wrap(state.zF);
        vfe.zR = state.zR;
        vfe.eU = Dollars.wrap(state.eU);
        vfe.qU = Dollars.wrap(state.qU);
        vfe.bU = Dollars.wrap(state.bU);
        vfe.hU = Dollars.wrap(state.hU);
    }

    function denominatorOf(bytes32 ccy) external view returns (uint256) {
        return Valuations.denominator(_coreStorage().vfes[ccy]);
    }

    function navLPOf(bytes32 ccy) external view returns (uint256) {
        return Dollars.unwrap(Valuations.navLP(_coreStorage().vfes[ccy]));
    }

    function checkGlobal() external view {
        Valuations.checkGlobal(_coreStorage());
    }

    function checkRemovalBound(bytes32 ccy, uint256 requiredR) external view {
        Valuations.checkRemovalBound(_coreStorage(), ccy, requiredR);
    }

    function checkStableRow(bytes32 ccy) external view {
        Valuations.checkStableRow(_coreStorage(), ccy);
    }

    /// @dev Direct-door invariant seam: raw state is seeded only to test the
    /// checkpoint whose job is detecting impossible post-operation states.
    function checkpoint(bytes32 ccy) external selfLock {
        _touch(ccy);
    }
}
