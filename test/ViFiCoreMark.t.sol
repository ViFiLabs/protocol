// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars} from "src/utils/Money.sol";
import {AirlockHarness} from "test/utils/AirlockHarness.sol";
import {SettableAdapter} from "test/utils/AYCMocks.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

/// @notice The core's `mark` entry: the first direct door (spec 5.1).
/// @dev The ladder itself is proved against CM Example 7 in
/// `test/libraries/Airlock.t.sol`. What is proved here is everything the entry
/// owns and the library does not - the lock it takes for itself, the custody
/// read it supplies, the touched set it hands the checkpoint, and the log.
contract ViFiCoreMarkTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    address internal constant GOVERNANCE = address(0xBEEF);
    address internal constant KEEPER = address(0xCAFE);

    // CM's reference VFE, as in the library suite: E_U = 111, P_R = 18.
    uint256 internal constant SR = 100e18;
    uint256 internal constant SF = 1800e18;
    uint256 internal constant YF = 1000e18;
    uint256 internal constant WF = 500e18;
    uint256 internal constant ZF = 300e18;
    uint256 internal constant CU = 5e18;
    uint256 internal constant EU = 111e18;
    uint256 internal constant FLOAT = 20e18;

    AirlockHarness internal core;
    MockToken internal usdc;
    SettableAdapter internal adapter;

    function setUp() public {
        usdc = new MockToken("USD Coin", "USDC", 6);
        core = new AirlockHarness(GOVERNANCE, address(usdc));

        adapter = new SettableAdapter(133e6);
        DataTypes.AdmissionParams memory p = DataTypes.AdmissionParams({
            exposureCap: 1_000_000e6, haircut: 0, trustBand: 1e18, staleness: 1 days, harvestCadence: 1 days, validAt: 0
        });
        vm.prank(GOVERNANCE);
        core.listAdapter(address(adapter), p);
        core.seedBooked(address(adapter), 133e18);

        core.seedVfe(CCY, SR, SF, SR, YF, 0, ZF, WF, CU);
        core.seedBuckets(CCY, 3e18, 2e18, 1e18);
        core.register(CCY);
        core.seedFloat(FLOAT);

        vm.label(address(core), "ViFiCore");
        vm.label(address(adapter), "adapter");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         the entry                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Permissionless, and deliberately: the mark only enforces a
    /// protocol-favorable transition, so the caller's identity is irrelevant
    /// (D-I, "automation, not governance"). A stranger drives it as a keeper
    /// would.
    function test_mark_isPermissionless() public {
        adapter.set(128e6);

        vm.prank(KEEPER);
        core.mark(address(adapter));

        (,,,,,,,, uint256 eU) = core.row(CCY);
        assertEq(core.floatOf(), 17e18, "the keeper's mark did not book");
        assertEq(eU, EU, "a loss the float covered still moved the ledger");
    }

    /// @dev The log carries the reading, signed, and names the adapter it keyed
    /// on rather than a currency - the booking spreads across every VFE, so no
    /// currency is the mark's subject (spec 4).
    function test_mark_emitsTheSignedReading() public {
        adapter.set(128e6);

        vm.expectEmit(true, false, false, true, address(core));
        emit IViFiCore.Marked(address(adapter), -5e18);
        core.mark(address(adapter));

        // A block's worth of time: a same-block gain books zero by design -
        // the trust band integrates from the last advance, so back-to-back
        // marks in one block cannot walk a jump in.
        vm.warp(block.timestamp + 1);
        adapter.set(138e6);
        vm.expectEmit(true, false, false, true, address(core));
        emit IViFiCore.Marked(address(adapter), 10e18);
        core.mark(address(adapter));
    }

    /// @dev The custody term is the core's own USDC balance, live. A donation
    /// is real backing and defers recognition of an impairment by exactly its
    /// size - stated as a property rather than left to be discovered, since it
    /// is the one input to this entry an outsider can move.
    function test_mark_custodyIsReadFromTheCoreBalance() public {
        usdc.mint(address(core), 5e6);
        adapter.set(128e6);

        core.mark(address(adapter));

        assertEq(core.floatOf(), FLOAT, "the donated backing did not absorb the residual");
    }

    /// @dev The direct door takes the lock itself and leaves through the same
    /// close-assert every session does, which is what puts I1-I5 over a ladder
    /// writing `S_U`, `E_U` and both pool legs at once. A mark deep enough to
    /// reach forced realization is the case that exercises all of them.
    function test_mark_closesTheCheckpoint() public {
        adapter.set(93e6);

        core.mark(address(adapter));

        (uint256 sU, uint256 sR, uint256 sF,, uint256 yF,, uint256 zF, uint256 hU, uint256 eU) = core.row(CCY);
        (uint256 qU, uint256 bU) = core.bucketsOf(CCY);
        assertEq(eU, sU + qU + bU + hU, "I1");
        assertEq(sF, WF + yF + zF, "I2");
        assertGe(sU, sR, "I4");
    }

    /// @dev Mutually exclusive with `unlock` by construction: a mark inside an
    /// open session would be a second door on the same checkpoint.
    function test_mark_revertsInsideAnOpenSession() public {
        adapter.set(128e6);

        vm.expectRevert(Errors.VFC__AlreadyUnlocked.selector);
        core.markWhileUnlocked(address(adapter));
    }

    function test_mark_gas() public {
        adapter.set(93e6);
        core.mark(address(adapter));
        vm.snapshotGasLastCall("ViFiCore.mark (P4- through forced realization)");
    }
}
