// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IExttload} from "v4-core/src/interfaces/IExttload.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {ViFiRouterStorage} from "src/ViFiRouterStorage.sol";
import {CoreSlots} from "src/libraries/CoreSlots.sol";
import {CurrencyDelta} from "src/libraries/CurrencyDelta.sol";
import {ActionConstants} from "src/libraries/ActionConstants.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Resolves and clears the router's open ViFi deltas.
/// @dev Descends from v4-periphery's `base/DeltaResolver.sol`. ViFi reads
/// full-width keys, determines asset class from the core's registration
/// layout, and clears external tokens with sync/settle/take or vFiat with
/// burn/mint.
abstract contract DeltaResolver is ViFiRouterStorage {
    using SafeERC20 for IERC20;

    /// @dev Clears the full negative delta, bounded by `maxAmount`. Registered
    /// vFiat burns claims; external tokens use sync, transfer, and settle.
    function _settleAll(bytes32 key, uint256 maxAmount, address payer) internal virtual {
        uint256 amount = _getFullDebt(key);
        require(amount <= maxAmount, Errors.VFR__MaximumInExceeded(maxAmount, amount));
        if (amount == 0) return;

        if (_isVFiat(key)) {
            i_core.burn(key, payer, amount);
        } else {
            Currency currency = _currency(key);
            i_core.sync(currency);
            _pay(currency, payer, amount);
            i_core.settle();
        }
    }

    /// @dev Clears the full positive delta if it meets `minAmount`. Registered
    /// vFiat mints claims; external tokens transfer from the core.
    function _takeAll(bytes32 key, address recipient, uint256 minAmount) internal virtual {
        uint256 amount = _getFullCredit(key);
        require(amount >= minAmount, Errors.VFR__MinimumOutNotMet(minAmount, amount));
        if (amount == 0) return;

        if (_isVFiat(key)) {
            i_core.mint(key, recipient, amount);
        } else {
            i_core.take(_currency(key), recipient, amount);
        }
    }

    /// @dev Pulls an external token directly to the core under ERC-20 allowance.
    /// Virtual so a Permit2 variant can replace only this payment hook.
    function _pay(Currency token, address payer, uint256 amount) internal virtual {
        IERC20(Currency.unwrap(token)).safeTransferFrom(payer, address(i_core), amount);
    }

    /// @dev Replaces `OPEN_DELTA` with the current positive input-asset delta.
    function _mapInputAmount(uint256 amount, bytes32 inputKey) internal view returns (uint256) {
        return amount == ActionConstants.OPEN_DELTA ? _getFullCredit(inputKey) : amount;
    }

    /// @dev Returns the magnitude of a negative delta, or zero.
    function _getFullDebt(bytes32 key) internal view returns (uint256) {
        int256 delta = _currencyDelta(key);
        return delta < 0 ? SafeCast.toUint256(-delta) : 0;
    }

    /// @dev Returns a positive delta, or zero.
    function _getFullCredit(bytes32 key) internal view returns (uint256) {
        int256 delta = _currencyDelta(key);
        return delta > 0 ? SafeCast.toUint256(delta) : 0;
    }

    /// @dev Reads this router's full-width delta from the core's transient store.
    function _currencyDelta(bytes32 key) internal view returns (int256 delta) {
        bytes32 slot = CurrencyDelta._computeSlot(address(this), key);
        bytes32 stored = IExttload(address(i_core)).exttload(slot);
        assembly ("memory-safe") {
            delta := stored
        }
    }

    /// @dev Registration is the discriminator, matching ViFiCore. In
    /// particular, an address-shaped registered currency id is still vFiat.
    function _isVFiat(bytes32 key) internal view returns (bool) {
        bytes32 stored = i_core.extsload(CoreSlots.fiatProxySlot(key));
        return _address(stored) != address(0);
    }

    /// @dev Narrows an external-token delta key to v4's address-backed Currency.
    function _currency(bytes32 key) internal pure returns (Currency) {
        return Currency.wrap(_address(key));
    }

    /// @dev Wrapper book ids are the registered external rwaFiat ERC-20
    /// addresses widened to bytes32; normalize explicitly to the address key.
    function rwaKey(bytes32 wrapper) internal pure returns (bytes32 normalized) {
        assembly ("memory-safe") {
            normalized := and(wrapper, 0xffffffffffffffffffffffffffffffffffffffff)
        }
    }

    function _address(bytes32 value) private pure returns (address result) {
        assembly ("memory-safe") {
            result := and(value, 0xffffffffffffffffffffffffffffffffffffffff)
        }
    }
}
