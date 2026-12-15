// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "@forge-std/Script.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";

/// @notice The file paths and pre-broadcast checks that every deploy script repeats.
/// @dev Scripts inherit this instead of `Script`. What a deploy builds stays in `Deploy.sol`;
/// this holds only what needs the forge script context: file reads, the signer, and the run report.
abstract contract ScriptUtils is Script {
    string internal constant CONFIG_PATH = "config.toml";
    string internal constant OUTPUT_DIR = "output/deployments/";
    string internal constant SAFE_DIR = "output/safe/";
    string internal constant PERMIT_DIR = "output/permits/";

    /// @dev ETH a Safe is given before a simulation sends as it. A forge script on a fork charges each call's gas
    /// to the sender, and a Safe holds no ETH of its own; the real batch is paid for by whoever executes it.
    uint256 internal constant SIMULATION_GAS_FLOAT = 1 ether;

    /// @dev The protocol-level config file.
    function _config() internal view returns (string memory) {
        return vm.readFile(CONFIG_PATH);
    }

    /// @dev A currency file. A missing or mistyped path fails by name, not as a bare cheatcode revert.
    function _currencyConfig(string memory path) internal view returns (string memory) {
        require(vm.exists(path), "currency config");
        return vm.readFile(path);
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
            _runAs(curator, calls);
        } else {
            SafeBatch.Call[] memory scheduled = Deploy.scheduleCalls(governance, calls);
            for (uint256 i = 0; i < calls.length; i++) {
                // The Safe may already have run the schedule batch; skip what is pending so a rerun
                // can still write the execute batch.
                bytes32 operationId = governance.hashOperation(curator, calls[i].to, calls[i].data);
                if (governance.getSchedule(operationId) != 0) continue;
                SafeBatch.Call[] memory one = new SafeBatch.Call[](1);
                one[0] = scheduled[i];
                _runAs(curator, one);
            }
            vm.warp(nowTimestamp + delay);
            _runAs(curator, Deploy.executeCalls(governance, calls));
            vm.warp(nowTimestamp);
        }
    }

    /// @dev Sends each call as `safe`, bubbling the first revert as it came.
    function _runAs(address safe, SafeBatch.Call[] memory calls) internal {
        // Without ETH the first call reverts with empty data before any code runs. It only raises the balance.
        vm.deal(safe, safe.balance + SIMULATION_GAS_FLOAT);
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(safe);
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

    /// @dev Where `sign-issuer-permit` leaves `currencyName`'s seed permit on this chain, and
    /// where `propose-currency-admission` looks for it: `output/permits/<chainId>/<currency>.json`.
    function _issuerPermitPath(string memory currencyName) internal view returns (string memory) {
        return string.concat(PERMIT_DIR, vm.toString(block.chainid), "/", vm.toLowercase(currencyName), ".json");
    }

    /// @dev Where `sign-issuer-permit` leaves the typed data the Issuer signs for `currencyName`, next to its permit:
    /// `output/permits/<chainId>/<currency>.typed-data.json`.
    function _issuerTypedDataPath(string memory currencyName) internal view returns (string memory) {
        return
            string.concat(PERMIT_DIR, vm.toString(block.chainid), "/", vm.toLowercase(currencyName), ".typed-data.json");
    }

    /// @dev Writes the typed data the Issuer's wallet signs, and refuses a file whose EIP-712 hash is
    /// not `digest`, the hash the permit and the admission check use.
    function _writeIssuerTypedData(string memory currencyName, string memory typedData, bytes32 digest)
        internal
        returns (string memory path)
    {
        require(vm.eip712HashTypedData(typedData) == digest, "typed data digest");
        vm.createDir(string.concat(PERMIT_DIR, vm.toString(block.chainid), "/"), true);
        path = _issuerTypedDataPath(currencyName);
        vm.writeFile(path, typedData);
    }

    /// @dev Writes the Issuer's stake and seed permit, with the digest it signs, for the Curator's proposal.
    /// The `signature` is whatever `permit` holds: the scripts leave it empty, and the Issuer pastes the
    /// wallet's signature into the file. The keeper and hooks are recorded for the operator to read; the
    /// proposal checks the signature against its own params, so a stale file is refused, not trusted.
    function _writeIssuerPermit(
        address keeper,
        string memory currencyName,
        address ssammHook,
        address varqHook,
        VifiKeeper.IssuerPermit memory permit,
        bytes32 digest
    ) internal returns (string memory path) {
        vm.createDir(string.concat(PERMIT_DIR, vm.toString(block.chainid), "/"), true);
        path = _issuerPermitPath(currencyName);
        string memory k = "issuerPermit";
        vm.serializeAddress(k, "keeper", keeper);
        vm.serializeString(k, "currencyName", currencyName);
        vm.serializeAddress(k, "ssammHook", ssammHook);
        vm.serializeAddress(k, "varqHook", varqHook);
        vm.serializeString(k, "usdcAmount", vm.toString(permit.usdcAmount));
        vm.serializeString(k, "rwaAmount", vm.toString(permit.rwaAmount));
        vm.serializeString(k, "nonce", vm.toString(permit.nonce));
        vm.serializeString(k, "deadline", vm.toString(permit.deadline));
        vm.serializeBytes32(k, "digest", digest);
        vm.writeJson(vm.serializeBytes(k, "signature", permit.signature), path);
    }

    /// @dev The Issuer's seed permit `_writeIssuerPermit` left at `path`.
    function _readIssuerPermit(string memory path) internal view returns (VifiKeeper.IssuerPermit memory permit) {
        require(vm.exists(path), "issuer permit: run sign-issuer-permit");
        string memory json = vm.readFile(path);
        permit.usdcAmount = vm.parseUint(vm.parseJsonString(json, ".usdcAmount"));
        permit.rwaAmount = vm.parseUint(vm.parseJsonString(json, ".rwaAmount"));
        permit.nonce = vm.parseUint(vm.parseJsonString(json, ".nonce"));
        permit.deadline = vm.parseUint(vm.parseJsonString(json, ".deadline"));
        permit.signature = vm.parseJsonBytes(json, ".signature");
    }
}
