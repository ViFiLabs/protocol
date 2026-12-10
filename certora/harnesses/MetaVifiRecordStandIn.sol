// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { DataTypes } from "src/utils/DataTypes.sol";
import { Currency } from "v4-core/src/types/Currency.sol";

// The core as the factory's seed view reads it: a store of currency records. currency(id) returns the record held for
// id, the same within a rule, so a rule names the very fields the view read; its storage is free, so every record,
// reachable or not. It calls nothing out.
contract MetaVifiRecordStandIn {
    mapping(bytes32 => DataTypes.Currency) internal records;

    function currency(bytes32 id) external view returns (DataTypes.Currency memory) {
        return records[id];
    }

    // The fields the seed view reads, one getter each, for the rules.
    function provisionOf(bytes32 id) external view returns (uint256) {
        return records[id].provision;
    }

    function genesisOrOf(bytes32 id) external view returns (uint256) {
        return records[id].genesisOr;
    }

    function premiumOf(bytes32 id) external view returns (uint256) {
        return records[id].premium;
    }

    function bufferOf(bytes32 id) external view returns (uint256) {
        return records[id].buffer;
    }

    function ftOf(bytes32 id) external view returns (address) {
        return address(records[id].ft);
    }

    function ssammCurrency0Of(bytes32 id) external view returns (address) {
        return Currency.unwrap(records[id].ssammKey.currency0);
    }

    function ssammHooksOf(bytes32 id) external view returns (address) {
        return address(records[id].ssammKey.hooks);
    }
}
