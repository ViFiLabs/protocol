// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";

/// @notice The file paths and pre-broadcast checks that every deploy script repeats.
/// @dev Scripts inherit this instead of `Script`. What a deploy builds stays in `Deploy.sol`;
/// this holds only what needs the forge script context: file reads, the signer, and the run report.
abstract contract ScriptUtils is Script {
    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";

    /// @dev The protocol-level config file.
    function _config() internal view returns (string memory) {
        return vm.readFile(CONFIG_PATH);
    }

    /// @dev A currency file. A missing or mistyped path fails by name, not as a bare cheatcode revert.
    function _currencyConfig(string memory path) internal view returns (string memory) {
        require(vm.exists(path), "currency config");
        return vm.readFile(path);
    }

    /// @dev Stops a run signed by the wrong key before it sends a transaction.
    function _requireSigner(address expected, string memory role) internal view {
        require(msg.sender == expected, string.concat("script broadcaster is not ", role));
    }

    /// @dev Stops a run on an operator-supplied address with no code. A call to such an address
    /// can succeed and do nothing.
    function _requireCode(address target, string memory name) internal view {
        require(target.code.length != 0, name);
    }

    /// @dev The path of this chain's run report for `name`, with its directory created.
    function _reportPath(string memory name) internal returns (string memory) {
        vm.createDir(OUTPUT_DIR, true);
        return string.concat(OUTPUT_DIR, name, ".chain_", vm.toString(block.chainid), ".json");
    }
}
