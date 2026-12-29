// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {AycLib} from "src/lib/AycLib.sol";

// WaterfallLib's mark and AycLib's payout funding on a scene of their own, over one free registry, so both run as
// their real bodies; the storage they read is this contract's, left free, and each function forwards its arguments
// unchanged.
contract WaterfallLibMarkHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;
    mapping(address => uint256) internal aycMarked;
    DataTypes.AycRegistry internal ayc;
    IERC20 internal usdc;

    // WaterfallLib.markYield is external; it runs by delegatecall on this contract's storage. Since 09b858ed it also
    // returns the backing its snapshot read; this entry returns the first three, as before (no rule reads the fourth).
    function markYield(uint256 aU, uint256 tU) external returns (uint256 y, uint256 newAU, uint256 shortfall) {
        (y, newAU, shortfall,) = WaterfallLib.markYield(currencies, currencyIds, aycMarked, aU, tU, usdc, ayc);
    }

    // AycLib.fund is external; it runs by delegatecall on this contract's storage.
    function fund(uint256 amount) external returns (uint256 friction) {
        return AycLib.fund(ayc, aycMarked, usdc, amount);
    }

    // Reads of the storage the two functions use, so a rule sees each book before and after them; no arithmetic.
    function hubOf(bytes32 id) external view returns (uint256) {
        return currencies[id].hU;
    }

    function vaultFeeOf(bytes32 id) external view returns (uint256) {
        return currencies[id].qU;
    }

    function rentOf(bytes32 id) external view returns (uint256) {
        return currencies[id].bU;
    }

    function escrowOf(bytes32 id) external view returns (uint256) {
        return currencies[id].sU;
    }

    function isTerminated(bytes32 id) external view returns (bool) {
        return currencies[id].terminated;
    }

    function currencyCount() external view returns (uint256) {
        return currencyIds.length;
    }

    // Zero past the end of the registry, so a read of an empty slot never reverts.
    function currencyAt(uint256 i) external view returns (bytes32) {
        return i < currencyIds.length ? currencyIds[i] : bytes32(0);
    }

    function venueCount() external view returns (uint256) {
        return ayc.venues.length;
    }

    // Zero past the end of the venue list, so a read of an empty slot never reverts.
    function venueAt(uint256 i) external view returns (address) {
        return i < ayc.venues.length ? ayc.venues[i] : address(0);
    }

    function watermarkOf(address venue) external view returns (uint256) {
        return aycMarked[venue];
    }

    // The registry's paid-out venue gain waiting for the next mark, a field the client's fix adds.
    function pendingGainOf() external view returns (uint256) {
        return ayc.pendingGain;
    }

    function exposureCapOf(address venue) external view returns (uint256) {
        return ayc.params[venue].exposureCap;
    }

    function usdcToken() external view returns (address) {
        return address(usdc);
    }
}
