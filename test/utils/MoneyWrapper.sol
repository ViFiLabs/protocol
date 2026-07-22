// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Dollars, Fiat, MoneyLibrary} from "src/utils/Money.sol";

/// @notice Thin external wrapper over MoneyLibrary so tests can fuzz the
/// internal members and `vm.expectRevert` at a real call boundary. Operator
/// wrappers exist so arithmetic panics surface from this call, not the test.
contract MoneyWrapper {
    function scaleFactor(uint8 decimals) external pure returns (uint256) {
        return MoneyLibrary.scaleFactor(decimals);
    }

    function toDollars(uint256 native, uint256 factor) external pure returns (Dollars) {
        return MoneyLibrary.toDollars(native, factor);
    }

    function toFiat(uint256 native, uint256 factor) external pure returns (Fiat) {
        return MoneyLibrary.toFiat(native, factor);
    }

    function toNativeDollars(Dollars a, uint256 factor) external pure returns (uint256 native, Dollars residue) {
        return MoneyLibrary.toNative(a, factor);
    }

    function toNativeFiat(Fiat a, uint256 factor) external pure returns (uint256 native, Fiat residue) {
        return MoneyLibrary.toNative(a, factor);
    }

    function addDollars(Dollars a, Dollars b) external pure returns (Dollars) {
        return a + b;
    }

    function subDollars(Dollars a, Dollars b) external pure returns (Dollars) {
        return a - b;
    }

    function addFiat(Fiat a, Fiat b) external pure returns (Fiat) {
        return a + b;
    }

    function subFiat(Fiat a, Fiat b) external pure returns (Fiat) {
        return a - b;
    }
}
