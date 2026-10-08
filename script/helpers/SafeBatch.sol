// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {StdConstants} from "@forge-std/StdConstants.sol";

/// @notice Safe{Wallet} Transaction Builder batches: the JSON a Safe signer imports, reviews and signs.
/// @dev Raw calldata only (`contractMethod: null`), so what the Safe executes is byte for byte what
/// the `Deploy` helpers encoded and the tests exercised. Values are decimal strings and the chain id
/// is a string, the shapes the Transaction Builder itself writes. Pure encoding: the file write is
/// the script's (`ScriptUtils._writeSafeBatch`), so a test can check the JSON without a filesystem.
/// @dev `name` and `description` are written unescaped. Reject bytes outside printable ASCII,
/// plus quotes and backslashes, before adding either string to JSON.
library SafeBatch {
    /// @notice One call the Safe will make, in batch order.
    struct Call {
        address to;
        uint256 value;
        bytes data;
    }

    /// @notice The Transaction Builder JSON for `calls`, executed by `safe` on `chainId`.
    function toJson(
        uint256 chainId,
        address safe,
        uint256 createdAtMs,
        string memory name,
        string memory description,
        Call[] memory calls
    ) internal pure returns (string memory json) {
        require(calls.length != 0, "empty batch");
        _requireSafeText(name);
        _requireSafeText(description);
        string memory transactions;
        for (uint256 i = 0; i < calls.length; i++) {
            transactions = string.concat(transactions, i == 0 ? "" : ",", _transaction(calls[i]));
        }
        json = string.concat(
            '{"version":"1.0","chainId":"',
            StdConstants.VM.toString(chainId),
            '","createdAt":',
            StdConstants.VM.toString(createdAtMs),
            ',"meta":{"name":"',
            name,
            '","description":"',
            description,
            '","txBuilderVersion":"1.18.0","createdFromSafeAddress":"',
            StdConstants.VM.toString(safe),
            '"},"transactions":[',
            transactions,
            "]}"
        );
    }

    function _requireSafeText(string memory value) private pure {
        bytes memory data = bytes(value);
        for (uint256 i = 0; i < data.length; i++) {
            uint8 character = uint8(data[i]);
            require(
                character >= 0x20 && character <= 0x7e && character != 0x22 && character != 0x5c, "unsafe batch text"
            );
        }
    }

    function _transaction(Call memory c) private pure returns (string memory) {
        return string.concat(
            '{"to":"',
            StdConstants.VM.toString(c.to),
            '","value":"',
            StdConstants.VM.toString(c.value),
            '","data":"',
            StdConstants.VM.toString(c.data),
            '","contractMethod":null,"contractInputsValues":null}'
        );
    }
}
