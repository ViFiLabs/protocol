// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MockOracleGate} from "src/mocks/MockOracleGate.sol";
import {AirlockHarness} from "test/utils/AirlockHarness.sol";
import {CoreStateDiff} from "test/utils/CoreStateDiff.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

contract ViFiCoreReallocateTest is Test {
    bytes32 internal constant CCY = bytes32((uint256(1) << 160) | uint256(0xc0ffee));
    bytes32 internal constant CCY_2 = bytes32((uint256(2) << 160) | uint256(0xbaddad));
    bytes32 internal constant UNTOUCHED = bytes32((uint256(3) << 160) | uint256(0xdecaf));

    address internal governance = makeAddr("governance");
    address internal allocator = makeAddr("allocator");
    address internal curator = makeAddr("curator");
    address internal stranger = makeAddr("stranger");

    AirlockHarness internal core;

    function setUp() public {
        core = new AirlockHarness(governance, address(2));
        core.seedRoles(allocator, curator);
        _seedCurrency(CCY);
    }

    function _seedCurrency(bytes32 ccy) internal {
        MockToken wrapper = new MockToken("RWA", "RWA", 18);
        MockToken fiatProxy = new MockToken("vFiat", "VF", 18);
        MockOracleGate openingGate = new MockOracleGate();
        openingGate.setNextRate(18e18);
        DataTypes.RegistrationParams memory p = DataTypes.RegistrationParams({
            ccy: ccy,
            wrapper: bytes32(uint256(uint160(address(wrapper)))),
            issuer: address(this),
            fiatProxy: address(fiatProxy),
            oracleGate: address(openingGate),
            gateConfig: DataTypes.OracleGateConfig({b: 0.05e18, m: 0.1e18, tauO: 30 minutes, tauStale: 30 days}),
            iR: 18e18,
            zeta: 0,
            uVifi: 100e18,
            uUser: 0,
            gamma: 0,
            alphaShare: 0,
            aSS: 1_000,
            fSS: 0,
            tau: 7 days,
            params: DataTypes.CurrencyParams({rrMax: 2e18, fundingN: 1, deployEpochCap: 100e18})
        });
        core.seedFloat(100e18);
        vm.prank(governance);
        core.registerCurrency(p);

        // Reallocation tests need a later, layered airlock state. Admission is
        // real; these narrow seeders move that admitted VFE to the test vector.
        core.seedVfe(ccy, 100e18, 1800e18, 100e18, 1000e18, 0, 300e18, 500e18, 100e18);
        core.seedBuckets(ccy, 100e18, 0, 0);
        core.seedOracle(ccy, 18e18, uint64(block.timestamp), 30 days);
        core.seedDeployCap(ccy, 100e18);
    }

    function _one(DataTypes.Passage passage, bytes32 ccy, uint256 amount)
        internal
        pure
        returns (DataTypes.Reallocation[] memory moves)
    {
        moves = new DataTypes.Reallocation[](1);
        moves[0] = DataTypes.Reallocation({passage: passage, ccy: ccy, amount: amount});
    }

    function test_reallocate_gateMatrixRejectsNonAllocatorForAllFivePassages() public {
        DataTypes.Passage[5] memory passages = [
            DataTypes.Passage.FloatToHub,
            DataTypes.Passage.HubToFloat,
            DataTypes.Passage.HubToHeadroom,
            DataTypes.Passage.HubToDepth,
            DataTypes.Passage.DepthToHub
        ];

        for (uint256 i = 0; i < passages.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, stranger, allocator));
            vm.prank(stranger);
            core.reallocate(_one(passages[i], CCY, 1e18));
        }
    }

    function test_reallocate_allocatorCanDriveTheWholeWithinCapMatrix() public {
        core.seedFloat(20e18);
        DataTypes.Reallocation[] memory moves = new DataTypes.Reallocation[](5);
        moves[0] = DataTypes.Reallocation(DataTypes.Passage.FloatToHub, CCY, 1e18);
        moves[1] = DataTypes.Reallocation(DataTypes.Passage.HubToFloat, CCY, 1e18);
        moves[2] = DataTypes.Reallocation(DataTypes.Passage.HubToHeadroom, CCY, 1e18);
        moves[3] = DataTypes.Reallocation(DataTypes.Passage.HubToDepth, CCY, 1e18);
        moves[4] = DataTypes.Reallocation(DataTypes.Passage.DepthToHub, CCY, 1e18);

        vm.prank(allocator);
        core.reallocate(moves);

        core.checkVfe(CCY);
        (uint192 spent,) = core.defendState(CCY);
        assertEq(spent, 1e18, "within-cap defend not accrued");
    }

    function test_reallocate_curatorEscalationDoesNotConsumeAllocatorBudget() public {
        core.seedDeployCap(CCY, 5e18);

        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 4e18));

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, allocator, curator));
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 6e18));

        vm.prank(curator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 6e18));

        (uint192 spent,) = core.defendState(CCY);
        assertEq(spent, 4e18, "Curator escalation consumed Allocator budget");
    }

    /// @dev The gate is a ladder, not an exact match: wherever the Allocator
    /// suffices, the Curator does too. Under the old exact-role gate the
    /// Curator was refused every within-cap defend and all four other
    /// passages - it could move above the cap but not below it.
    function test_reallocate_curatorSatisfiesEveryAllocatorGate() public {
        core.seedFloat(20e18);
        DataTypes.Reallocation[] memory moves = new DataTypes.Reallocation[](5);
        moves[0] = DataTypes.Reallocation(DataTypes.Passage.FloatToHub, CCY, 1e18);
        moves[1] = DataTypes.Reallocation(DataTypes.Passage.HubToFloat, CCY, 1e18);
        moves[2] = DataTypes.Reallocation(DataTypes.Passage.HubToHeadroom, CCY, 1e18);
        moves[3] = DataTypes.Reallocation(DataTypes.Passage.HubToDepth, CCY, 1e18);
        moves[4] = DataTypes.Reallocation(DataTypes.Passage.DepthToHub, CCY, 1e18);

        vm.prank(curator);
        core.reallocate(moves);

        core.checkVfe(CCY);
        (uint192 spent,) = core.defendState(CCY);
        assertEq(spent, 0, "a Curator within-cap defend consumed the Allocator budget");
    }

    /// @dev The cap guards the outcome, so it prices by route. Under
    /// devaluation P7 mints `dR < amount` against the same hub dollar, so it
    /// grows `C_U` by the shortfall - and `[HubToDepth a, DepthToHub a*lambda]`
    /// nets to an unbudgeted defend of `a*(1 - lambda)` if only P6 is charged.
    function test_reallocate_hubToDepthChargesItsDevaluationShortfall() public {
        // P_R = S_F/S_R = 9 against O_R = 18, so lambda = 0.5. The extra supply
        // rests parked, which keeps I3 whole.
        core.seedVfe(CCY, 200e18, 1800e18, 100e18, 1000e18, 100e18, 300e18, 500e18, 100e18);
        core.seedBuckets(CCY, 100e18, 0, 0);
        core.seedDeployCap(CCY, 100e18);

        assertEq(core.headroomAddedBy(CCY, DataTypes.Passage.HubToDepth, 10e18), 5e18, "wrong P7 headroom");

        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToDepth, CCY, 10e18));

        (uint192 spent,) = core.defendState(CCY);
        assertEq(spent, 5e18, "the composed route deployed outside the budget");
    }

    /// @dev At equilibrium and above, P7 mints at par or better, so it grows no
    /// buffer and consumes no defend budget. Charging it would price a move
    /// that did not defend anything.
    function test_reallocate_hubToDepthAtParityChargesNothing() public {
        assertEq(core.headroomAddedBy(CCY, DataTypes.Passage.HubToDepth, 10e18), 0, "parity P7 was charged");

        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToDepth, CCY, 10e18));

        (uint192 spent,) = core.defendState(CCY);
        assertEq(spent, 0, "a parity P7 consumed the defend budget");
    }

    /// @dev Spec 9.8 caps the defend spend at 25% of the VFE's `E_U`, and `E_U`
    /// moves, so the clamp binds at use time rather than only where the
    /// parameter was written.
    function test_reallocate_deployCapIsClampedAtAQuarterOfEscrow() public {
        // E_U = S_R + C_U + H_U = 300, so the live ceiling is 75 whatever the
        // Curator set.
        core.seedDeployCap(CCY, 200e18);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, allocator, curator));
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 76e18));

        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 75e18));

        (uint192 spent,) = core.defendState(CCY);
        assertEq(spent, 75e18, "the clamped cap did not admit its own ceiling");
    }

    function test_reallocate_zeroDeployCapIsCuratorOnly() public {
        core.seedDeployCap(CCY, 0);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, allocator, curator));
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 1e18));

        vm.prank(curator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 1e18));

        (uint192 spent,) = core.defendState(CCY);
        assertEq(spent, 0, "Curator-only move accrued");
    }

    /// @dev The window is anchored at its own first spend, never on a calendar
    /// boundary. A fixed boundary admits a full cap just before it and another
    /// just after, so two caps land inside one window's length.
    function test_reallocate_defendWindowRunsOneLengthFromItsFirstSpend() public {
        core.seedDeployCap(CCY, 10e18);
        assertEq(core.defendWindowLength(), 1 days, "compiled window length");

        vm.warp(1_000_000);
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 6e18));
        (uint192 spent0, uint64 start0) = core.defendState(CCY);
        assertEq(spent0, 6e18, "first window spend");
        assertEq(start0, 1_000_000, "the first spend did not anchor the window");

        // A later spend inside the window accumulates and must NOT re-stamp the
        // start: a deadline that slides with each move never arrives.
        vm.warp(1_000_000 + 12 hours);
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 4e18));
        (uint192 spent1, uint64 start1) = core.defendState(CCY);
        assertEq(spent1, 10e18, "the second spend did not accumulate");
        assertEq(start1, start0, "the window start slid forward");

        // One second short of a full length, the budget is still spent.
        vm.warp(uint256(start0) + 1 days - 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, allocator, curator));
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 1));

        vm.warp(uint256(start0) + 1 days);
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 5e18));
        (uint192 spent2, uint64 start2) = core.defendState(CCY);
        assertEq(spent2, 5e18, "the new window did not reset the budget");
        assertEq(start2, uint64(uint256(start0) + 1 days), "the new window did not re-anchor");
    }

    function test_reallocate_governanceIsInterimSuperuser() public {
        core.seedDeployCap(CCY, 0);

        vm.prank(governance);
        core.reallocate(_one(DataTypes.Passage.HubToHeadroom, CCY, 1e18));

        (uint192 spent,) = core.defendState(CCY);
        assertEq(spent, 0, "Curator-gated governance path accrued");
    }

    /// @dev Every check the batch runs sits inside the loop, so an empty batch
    /// used to step over all of them and still open the lock, run the close
    /// checkpoint and return - for any caller at all.
    function test_reallocate_revertsForAnEmptyBatch() public {
        DataTypes.Reallocation[] memory none = new DataTypes.Reallocation[](0);

        vm.expectRevert(Errors.VFC__EmptyReallocation.selector);
        vm.prank(stranger);
        core.reallocate(none);

        vm.expectRevert(Errors.VFC__EmptyReallocation.selector);
        vm.prank(allocator);
        core.reallocate(none);
    }

    function test_reallocate_revertsForTerminatedCurrency() public {
        core.seedStatus(CCY, DataTypes.Status.Terminated);

        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__CurrencyNotActive.selector, CCY));
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToFloat, CCY, 1e18));
    }

    function test_reallocate_revertsForUnregisteredCurrency() public {
        vm.expectRevert(Errors.VFC__NotVFiat.selector);
        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.HubToFloat, bytes32(uint256(99)), 1e18));
    }

    function test_reallocate_emitsTheDepthToHubPartialFill() public {
        vm.expectEmit(true, false, false, true, address(core));
        emit IViFiCore.Reallocated(CCY, DataTypes.Passage.DepthToHub, 37.5e18);

        vm.prank(allocator);
        core.reallocate(_one(DataTypes.Passage.DepthToHub, CCY, 100e18));
    }

    function test_reallocate_midBatchRevertRollsBackEveryPriorMove() public {
        core.seedFloat(20e18);
        CoreStateDiff.Snapshot memory before_ = CoreStateDiff.snapshot(vm, address(core), CCY);
        DataTypes.Reallocation[] memory moves = new DataTypes.Reallocation[](2);
        moves[0] = DataTypes.Reallocation(DataTypes.Passage.FloatToHub, CCY, 5e18);
        moves[1] = DataTypes.Reallocation(DataTypes.Passage.HubToFloat, CCY, 200e18);

        vm.expectRevert(abi.encodeWithSelector(Errors.AIRLOCK__InsufficientHub.selector, CCY, 200e18, 105e18));
        vm.prank(allocator);
        core.reallocate(moves);

        CoreStateDiff.Snapshot memory after_ = CoreStateDiff.snapshot(vm, address(core), CCY);
        assertTrue(CoreStateDiff.identical(before_, after_), "VFE or singleton state escaped the revert");
    }

    function test_reallocate_multiCurrencyBatchChecksTouchedCurrenciesAndDedupesRepeats() public {
        _seedCurrency(CCY_2);
        core.seedVfe(UNTOUCHED, 0, 0, 0, 0, 0, 0, 0, 0);
        core.seedEscrowAggregate(UNTOUCHED, 1);
        core.seedFloat(20e18);
        DataTypes.Reallocation[] memory moves = new DataTypes.Reallocation[](4);
        moves[0] = DataTypes.Reallocation(DataTypes.Passage.FloatToHub, CCY, 1e18);
        moves[1] = DataTypes.Reallocation(DataTypes.Passage.FloatToHub, CCY_2, 2e18);
        moves[2] = DataTypes.Reallocation(DataTypes.Passage.HubToFloat, CCY, 1e18);
        moves[3] = DataTypes.Reallocation(DataTypes.Passage.HubToHeadroom, CCY, 1e18);

        vm.prank(allocator);
        core.reallocate(moves);

        core.checkVfe(CCY);
        core.checkVfe(CCY_2);
        assertEq(core.floatOf(), 18e18, "wrong multi-currency float result");
    }

    function test_fuzz_reallocate_batchClosesI1ToI5(uint256 floatIn, uint256 defend, uint256 deploy, uint256 pull)
        public
    {
        floatIn = bound(floatIn, 1e12, 10e18);
        defend = bound(defend, 1e12, 10e18);
        deploy = bound(deploy, 1e12, 10e18);
        pull = bound(pull, 1e12, 20e18);
        core.seedFloat(100e18);
        core.seedDeployCap(CCY, 1000e18);
        DataTypes.Reallocation[] memory moves = new DataTypes.Reallocation[](4);
        moves[0] = DataTypes.Reallocation(DataTypes.Passage.FloatToHub, CCY, floatIn);
        moves[1] = DataTypes.Reallocation(DataTypes.Passage.HubToHeadroom, CCY, defend);
        moves[2] = DataTypes.Reallocation(DataTypes.Passage.HubToDepth, CCY, deploy);
        moves[3] = DataTypes.Reallocation(DataTypes.Passage.DepthToHub, CCY, pull);

        vm.prank(allocator);
        core.reallocate(moves);

        core.checkVfe(CCY);
    }

    function test_reallocate_gas() public {
        core.seedFloat(20e18);
        DataTypes.Reallocation[] memory moves = new DataTypes.Reallocation[](2);
        moves[0] = DataTypes.Reallocation(DataTypes.Passage.FloatToHub, CCY, 1e18);
        moves[1] = DataTypes.Reallocation(DataTypes.Passage.HubToHeadroom, CCY, 1e18);

        vm.prank(allocator);
        core.reallocate(moves);
        vm.snapshotGasLastCall("ViFiCore.reallocate (two moves, one currency)");
    }
}
