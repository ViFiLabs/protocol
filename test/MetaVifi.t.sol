// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {GuarantorLib} from "src/lib/GuarantorLib.sol";
import {MintLib} from "src/lib/MintLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {TerminationLib} from "src/lib/TerminationLib.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";
import {MetaVifi} from "src/MetaVifi.sol";

contract MetaVifiTest is ForkFixture {
    // The constructor and governance binding need no fork.
    function setUp() public override {}

    function test_bytecodeSize_belowEip170() public {
        MetaVifi metaVifi = _deployGovernedCore(RR_MAX);
        uint256 size = CoreProxy.implementationOf(address(metaVifi)).code.length;
        assertLt(size, 24_576, "MetaVifi runtime exceeds the size budget");
    }

    // The harness is test-only and never deployed, so only its snapshot value is recorded.
    function test_bytecodeSize_librariesBelowEip170() public {
        _deployGovernedCore(RR_MAX);
        assertLt(address(AirlockLib).code.length, 24_576, "AirlockLib runtime exceeds the size budget");
        assertLt(address(TerminationLib).code.length, 24_576, "TerminationLib runtime exceeds the size budget");
        assertLt(address(AycLib).code.length, 24_576, "AycLib runtime exceeds the size budget");
        assertLt(address(WaterfallLib).code.length, 24_576, "WaterfallLib runtime exceeds the size budget");
        assertLt(address(OtcLib).code.length, 24_576, "OtcLib runtime exceeds the size budget");
        assertLt(address(GuarantorLib).code.length, 24_576, "GuarantorLib runtime exceeds the size budget");
        assertLt(address(VARQLib).code.length, 24_576, "VARQLib runtime exceeds the size budget");
        assertLt(address(MintLib).code.length, 24_576, "MintLib runtime exceeds the size budget");
    }

    // The core has no fallback, so a selector it no longer defines reverts with no data. A selector it still
    // defines refuses a stranger with a named error, which is the control for the empty-data check.
    function test_deletedStubs_revertWithEmptyData() public {
        MetaVifi metaVifi = _deployGovernedCore(RR_MAX);
        _assertRevertsWithEmptyData(address(metaVifi), abi.encodeWithSignature("setAdapter(address)", address(1)));
        _assertRevertsWithEmptyData(address(metaVifi), abi.encodeWithSignature("deployIdle(uint256)", uint256(1)));
        _assertRevertsWithEmptyData(
            address(metaVifi),
            abi.encodeWithSignature("setOtcPremiumLimit(bytes32,uint256)", bytes32(uint256(1)), uint256(1))
        );

        (bool ok, bytes memory ret) =
            address(metaVifi).call(abi.encodeWithSignature("deployIdle(address,uint256)", address(1), uint256(1)));
        assertFalse(ok, "a stranger cannot deploy idle USDC");
        assertGt(ret.length, 0, "the live selector refuses with a named error");
    }

    function test_bytecodeSize_snapshots() public {
        MetaVifi metaVifi = _deployGovernedCore(RR_MAX);
        MetaVifiHarness harness = _deployGovernedHarness(RR_MAX);
        vm.snapshotValue("MetaVifi bytecode size", CoreProxy.implementationOf(address(metaVifi)).code.length);
        vm.snapshotValue("MetaVifiHarness bytecode size", CoreProxy.implementationOf(address(harness)).code.length);
        vm.snapshotValue("AycLib bytecode size", address(AycLib).code.length);
    }

    function _assertRevertsWithEmptyData(address target, bytes memory callData) internal {
        (bool ok, bytes memory ret) = target.call(callData);
        assertFalse(ok, "the deleted selector must not run");
        assertEq(ret.length, 0, "the deleted selector must revert with empty data");
    }
}
