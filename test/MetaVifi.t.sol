// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";
import {MetaVifi} from "src/MetaVifi.sol";

contract MetaVifiTest is ForkFixture {
    // The constructor and governance binding need no fork.
    function setUp() public override {}

    function test_bytecodeSize_belowEip170() public {
        MetaVifi core = _deployGovernedCore(RR_MAX);
        uint256 size = address(core).code.length;
        assertLt(size, 24_576, "MetaVifi runtime exceeds the size budget");
    }

    function test_bytecodeSize_harnessBelowEip170() public {
        MetaVifiHarness core = _deployGovernedHarness(RR_MAX);
        assertLt(address(core).code.length, 24_576, "MetaVifiHarness runtime exceeds the size budget");
        assertLt(address(AycLib).code.length, 24_576, "AycLib runtime exceeds the size budget");
    }

    function test_bytecodeSize_snapshots() public {
        MetaVifi core = _deployGovernedCore(RR_MAX);
        MetaVifiHarness harness = _deployGovernedHarness(RR_MAX);
        vm.snapshotValue("MetaVifi bytecode size", address(core).code.length);
        vm.snapshotValue("MetaVifiHarness bytecode size", address(harness).code.length);
        vm.snapshotValue("AycLib bytecode size", address(AycLib).code.length);
    }
}
