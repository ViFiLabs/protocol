// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";

// WaterfallLib's backing comparison on a scene of its own, over one free registry, so impairmentResidual runs as its
// real body; the storage it reads is this contract's, left free, and the door forwards its arguments unchanged.
contract WaterfallLibResidualHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;
    mapping(address => uint256) internal aycMarked;
    DataTypes.AycRegistry internal ayc;
    IERC20 internal usdc;

    // WaterfallLib.impairmentResidual is external; it runs by delegatecall on this contract's storage.
    function impairmentResidual(uint256 aU, uint256 tU) external view returns (uint256 residual, uint256 vaultClaim) {
        return WaterfallLib.impairmentResidual(currencies, currencyIds, aU, tU, usdc, ayc, aycMarked);
    }
}
