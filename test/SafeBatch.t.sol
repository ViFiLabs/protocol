// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";

/// @dev `SafeBatch.toJson` is `internal`; this wrapper exposes it.
contract SafeBatchWrapper {
    function toJson(
        uint256 chainId,
        address safe,
        uint256 createdAtMs,
        string memory name,
        string memory description,
        SafeBatch.Call[] memory calls
    ) external pure returns (string memory) {
        return SafeBatch.toJson(chainId, safe, createdAtMs, name, description, calls);
    }
}

/// @notice The Transaction Builder file a Safe signer imports: every call must survive the JSON byte
/// for byte, since the Safe executes exactly what the file says.
contract SafeBatchTest is Test {
    SafeBatchWrapper internal wrapper = new SafeBatchWrapper();
    address internal constant SAFE = 0xeaD4Bb08faD2b3891E955f7ea9CF60f1E25145F0;

    function _calls() internal pure returns (SafeBatch.Call[] memory calls) {
        calls = new SafeBatch.Call[](2);
        calls[0] = SafeBatch.Call({to: address(0xA11CE), value: 0, data: hex"deadbeef"});
        calls[1] = SafeBatch.Call({to: address(0xB0B), value: 7, data: abi.encodeWithSignature("f(uint256)", 42)});
    }

    function test_toJson_roundTripsEveryCall() public view {
        string memory json = wrapper.toJson(84_532, SAFE, 1_700_000_000_000, "Admit NGN", "three calls", _calls());

        assertEq(vm.parseJsonString(json, ".version"), "1.0", "version");
        assertEq(vm.parseJsonString(json, ".chainId"), "84532", "chain id is a string");
        assertEq(vm.parseJsonUint(json, ".createdAt"), 1_700_000_000_000, "createdAt");
        assertEq(vm.parseJsonString(json, ".meta.name"), "Admit NGN", "name");
        assertEq(vm.parseJsonAddress(json, ".meta.createdFromSafeAddress"), SAFE, "safe");

        SafeBatch.Call[] memory calls = _calls();
        for (uint256 i = 0; i < calls.length; i++) {
            string memory at = string.concat(".transactions[", vm.toString(i), "]");
            assertEq(vm.parseJsonAddress(json, string.concat(at, ".to")), calls[i].to, "to");
            assertEq(vm.parseJsonString(json, string.concat(at, ".value")), vm.toString(calls[i].value), "value");
            assertEq(vm.parseJsonBytes(json, string.concat(at, ".data")), calls[i].data, "data");
        }
    }

    function test_toJson_refusesAnEmptyBatch() public {
        vm.expectRevert(bytes("empty batch"));
        wrapper.toJson(84_532, SAFE, 0, "x", "y", new SafeBatch.Call[](0));
    }

    function test_toJson_refusesQuoteInName() public {
        vm.expectRevert(bytes("unsafe batch text"));
        wrapper.toJson(84_532, SAFE, 0, "NGN\"injected", "description", _calls());
    }

    function test_toJson_refusesBackslashInDescription() public {
        vm.expectRevert(bytes("unsafe batch text"));
        wrapper.toJson(84_532, SAFE, 0, "NGN", "bad\\description", _calls());
    }

    function test_toJson_refusesControlByteInName() public {
        vm.expectRevert(bytes("unsafe batch text"));
        wrapper.toJson(84_532, SAFE, 0, "NGN\n", "description", _calls());
    }
}
