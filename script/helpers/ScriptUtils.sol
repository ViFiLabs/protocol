// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice The file paths and pre-broadcast checks that every deploy script repeats.
/// @dev Scripts inherit this instead of `Script`. What a deploy builds stays in `Deploy.sol`;
/// this holds only what needs the forge script context: file reads, the signer, and the run report.
abstract contract ScriptUtils is Script {
    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";
    string internal constant SAFE_DIR = "output/safe/";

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

    /// @dev Run a direct or scheduled batch as its Curator before a script writes Safe JSON.
    /// Restore the script timestamp after a successful delayed simulation.
    function _simulateCuratorBatch(
        VifiGovernance governance,
        address curator,
        SafeBatch.Call[] memory calls,
        uint32 delay
    ) internal {
        uint256 nowTimestamp = block.timestamp;
        if (delay == 0) {
            _runAsCurator(curator, calls);
        } else {
            SafeBatch.Call[] memory scheduled = Deploy.scheduleCalls(governance, calls);
            for (uint256 i = 0; i < calls.length; i++) {
                // The Safe may already have run the schedule batch; skip what is pending so a rerun
                // can still write the execute batch.
                bytes32 operationId = governance.hashOperation(curator, calls[i].to, calls[i].data);
                if (governance.getSchedule(operationId) != 0) continue;
                SafeBatch.Call[] memory one = new SafeBatch.Call[](1);
                one[0] = scheduled[i];
                _runAsCurator(curator, one);
            }
            vm.warp(nowTimestamp + delay);
            _runAsCurator(curator, Deploy.executeCalls(governance, calls));
            vm.warp(nowTimestamp);
        }
    }

    function _runAsCurator(address curator, SafeBatch.Call[] memory calls) private {
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(curator);
            (bool ok, bytes memory ret) = calls[i].to.call{value: calls[i].value}(calls[i].data);
            if (!ok) {
                assembly ("memory-safe") {
                    revert(add(ret, 0x20), mload(ret))
                }
            }
        }
    }

    /// @dev The path of this chain's run report for `name`, with its directory created.
    function _reportPath(string memory name) internal returns (string memory) {
        vm.createDir(OUTPUT_DIR, true);
        return string.concat(OUTPUT_DIR, name, ".chain_", vm.toString(block.chainid), ".json");
    }

    /// @dev Writes a Transaction Builder batch for `safe` to `output/safe/<chainId>/<fileName>.json`.
    /// Disposable like every `output/` report: the record of an executed batch is the Safe's own
    /// transaction on-chain, whose hash goes into `deployments/<chainId>.md`.
    function _writeSafeBatch(
        address safe,
        string memory fileName,
        string memory name,
        string memory description,
        SafeBatch.Call[] memory calls
    ) internal returns (string memory path) {
        string memory dir = string.concat(SAFE_DIR, vm.toString(block.chainid), "/");
        vm.createDir(dir, true);
        path = string.concat(dir, fileName, ".json");
        vm.writeFile(path, SafeBatch.toJson(block.chainid, safe, block.timestamp * 1000, name, description, calls));
    }
}
