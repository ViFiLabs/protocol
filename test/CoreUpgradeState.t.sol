// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {PendingLossFixture} from "test/PendingLossWindow.t.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {CoreNext} from "test/utils/CoreNext.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice What a currency, a role table and a running clock from before an upgrade look like to the new logic. The
/// core starts as the current build and this test contract is the upgrader
contract CoreUpgradeStateTest is ForkFixture {
    using CoreStateLib for MetaVifi;

    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant NEW_VALUE = 7;
    // OpenZeppelin Initializable's namespaced slot: the low 8 bytes are the version that ran
    bytes32 internal constant INITIALIZABLE_SLOT = 0xf0c57e16840df040f15088dc2f81fe391c3923bec73e23a9662efc9c229c6a00;

    MetaVifi internal meta;
    ViFiFactory internal factory_;
    TestSwapper internal router;
    bytes32 internal id;
    address internal holder = makeAddr("holder");
    address internal allocator = makeAddr("allocatorOnly");
    address internal curator = makeAddr("curatorOnly");
    address internal admin = makeAddr("adminOnly");
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();
        hookTau = 1 days;
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory_ = _deployFactory(meta);
        meta.setFactory(address(factory_));
        _deployKeeper(meta, factory_);
        fundUSDC(lp, 2 * PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), 2 * PROVISION);
        meta.putFloat(2 * PROVISION);
        vm.stopPrank();
        id = _admit(_currencyParams());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         New state                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgrade_aReinitializerInTheSameCallFillsTheNewMapping() public {
        bytes32 entry = keccak256(abi.encode(meta.currency(id)));
        uint256 float_ = meta.aU();

        meta.upgradeToAndCall(_next(_limits()), abi.encodeCall(CoreNext.initializeNewValue, (NEW_VALUE)));

        assertEq(CoreNext(address(meta)).newValueOf(id), NEW_VALUE, "filled for the old currency");
        assertEq(keccak256(abi.encode(meta.currency(id))), entry, "the old entry reads the same");
        assertEq(meta.aU(), float_, "the float reads the same");
        assertEq(uint64(uint256(vm.load(address(meta), INITIALIZABLE_SLOT))), 2, "the version moved on");
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        CoreNext(address(meta)).initializeNewValue(NEW_VALUE);

        _useEveryDoor();
    }

    function test_upgrade_withoutTheReinitializerAnOldCurrencyReadsZero() public {
        meta.upgradeToAndCall(_next(_limits()), "");
        assertEq(CoreNext(address(meta)).newValueOf(id), 0, "a new mapping is empty for an old currency");

        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, stranger, CoreNext.initializeNewValue.selector)
        );
        CoreNext(address(meta)).initializeNewValue(NEW_VALUE);

        CoreNext(address(meta)).initializeNewValue(NEW_VALUE);
        assertEq(CoreNext(address(meta)).newValueOf(id), NEW_VALUE, "the upgrader can still run it");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    New gated functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The role table was written for the old logic, so a function it does not name is the Admin's
    function test_upgrade_aNewGatedFunctionBelongsToTheAdminAtOnce() public {
        _appointCuratorAndAdmin();
        meta.upgradeToAndCall(_next(_limits()), "");

        vm.prank(admin);
        CoreNext(address(meta)).newDoor();
        assertEq(CoreNext(address(meta)).hits(), 1, "the Admin runs it with no delay");
        (bool immediate, uint32 delay) = governance.canCall(curator, address(meta), CoreNext.newDoor.selector);
        assertFalse(immediate, "the Curator cannot call it");
        assertEq(delay, 0, "nor schedule it");
        vm.expectRevert(Errors.Governance__AlreadyBound.selector);
        governance.bindMetaVifi(address(meta));
    }

    function test_upgrade_aMappingSentBeforeTheExecuteKeepsTheFunctionFromTheAdmin() public {
        _appointCuratorAndAdmin();
        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = CoreNext.newDoor.selector;
        governance.setTargetFunctionRole(address(meta), selectors, governance.CURATOR_ROLE());
        meta.upgradeToAndCall(_next(_limits()), "");

        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, admin, CoreNext.newDoor.selector));
        CoreNext(address(meta)).newDoor();

        bytes memory data = abi.encodeCall(CoreNext.newDoor, ());
        vm.prank(curator);
        governance.schedule(address(meta), data, 0);
        vm.warp(vm.getBlockTimestamp() + 1 days);
        vm.prank(curator);
        governance.execute(address(meta), data);
        assertEq(CoreNext(address(meta)).hits(), 1, "the Curator runs it after its delay");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Records made under the old limits             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_upgrade_aShorterGraceWindowClosesARunningBreachAtOnce() public {
        _withdrawIssuerShare(meta, id, 9_500);
        assertLt(meta.theta(id), meta.thetaMinOf(id), "in breach");
        vm.warp(vm.getBlockTimestamp() + 2 days);
        (DataTypes.ThetaOutcome outcome,) = keeper.enforceTermination(id);
        assertEq(uint8(outcome), uint8(DataTypes.ThetaOutcome.Curing), "five days left under the old window");

        CoreNext.Limits memory limits = _limits();
        limits.termination.graceWindow = 1 days;
        meta.upgradeToAndCall(_next(limits), "");

        vm.prank(stranger);
        (outcome,) = keeper.enforceTermination(id);
        assertEq(uint8(outcome), uint8(DataTypes.ThetaOutcome.Closed), "closed in the block of the upgrade");
        assertTrue(meta.currency(id).terminated, "for good");
    }

    function test_upgrade_aShorterDefendWindowResetsTheSpentBudgetEarly() public {
        uint256 spend = 100e6;
        CoreNext.Limits memory limits = _limits();
        limits.defendWindow = 3 days;
        meta.upgradeToAndCall(_next(limits), "");
        governance.grantRole(governance.ALLOCATOR_ROLE(), allocator, 0);
        meta.pushToHub(id, 1_000e6);
        vm.prank(allocator);
        meta.deployHubToHeadroom(id, spend);
        vm.warp(vm.getBlockTimestamp() + 1 days + 1);
        vm.prank(allocator);
        meta.deployHubToHeadroom(id, spend);
        assertEq(meta.defendSpentOf(id), 2 * spend, "one window of three days");

        meta.upgradeToAndCall(_next(_limits()), "");
        vm.prank(allocator);
        meta.deployHubToHeadroom(id, spend);
        assertEq(meta.defendSpentOf(id), spend, "a new window under the shorter length");
    }

    function test_upgrade_aNewThetaFloorRangeLeavesAnExistingFloor() public {
        CoreNext.Limits memory limits = _limits();
        limits.termination.thetaMinFloor = 2 * THETA_MIN;
        meta.upgradeToAndCall(_next(limits), "");

        assertEq(meta.thetaMinOf(id), THETA_MIN, "the old floor stands below the new range");
        vm.expectRevert(
            abi.encodeWithSelector(
                Errors.Core__ThetaMinOutOfRange.selector, THETA_MIN, 2 * THETA_MIN, THETA_MIN_CEILING
            )
        );
        meta.setThetaMin(id, THETA_MIN);
    }

    function test_upgrade_aLapsedCosignStaysOnRecord() public {
        meta.cosignTermination(id);
        uint256 cosignedAt = vm.getBlockTimestamp();
        vm.warp(cosignedAt + 7 days);
        meta.upgradeToAndCall(_next(_limits()), "");

        assertEq(meta.cosignedAtOf(id), cosignedAt, "never cleared, so the new logic's lapse judges it");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CosignExpired.selector, id));
        keeper.declareTermination(id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Helpers                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Every family of doors on a currency admitted before the upgrade: the swap, the hub, depth, the mark, a
    /// Guarantor's exit, the close and a holder's claim
    function _useEveryDoor() internal {
        fundUSDC(address(router), 1_000e6);
        uint256 ftOut = router.expansion(id, 1_000e6, holder);
        assertGt(ftOut, 0, "expansion");
        DataTypes.Currency memory c = meta.currency(id);
        vm.prank(holder);
        IERC20(address(c.ft)).transfer(address(router), ftOut / 2);
        assertGt(router.contraction(id, ftOut / 2, holder), 0, "contraction");

        meta.pushToHub(id, 1_000e6);
        meta.deployHubToHeadroom(id, 100e6);
        meta.pullFromHub(id, 100e6);
        (uint256 rPooled,) = keeper.addDepth(id, 500e6, 0, type(uint160).max);
        assertGt(rPooled, 0, "depth");
        keeper.markYield();

        (uint256 ftBack,) = _withdrawIssuerShare(meta, id, 1_000);
        assertGt(ftBack, 0, "a Guarantor exit");

        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "closed");
        vm.prank(holder);
        assertGt(meta.claimFiat(id, ftOut / 2), 0, "a holder's claim");
    }

    function _appointCuratorAndAdmin() internal {
        governance.grantRole(governance.CURATOR_ROLE(), curator, 1 days);
        governance.grantRole(governance.ADMIN_ROLE(), admin, 0);
    }

    function _limits() internal pure returns (CoreNext.Limits memory) {
        return CoreNext.Limits({pauseMax: PAUSE_MAX, defendWindow: DEFEND_WINDOW, termination: _terminationParams()});
    }

    /// @dev The one creation site of CoreNext in this contract, to stay inside the compiler's stack limit
    function _next(CoreNext.Limits memory limits) internal returns (address) {
        return address(new CoreNext(address(governance), limits, address(this)));
    }

    function _currencyParams() internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: "NGN",
            rwaFiat: Addresses.CNGN,
            rateSource: _gateFor("NGN"),
            issuer: issuer,
            provision: PROVISION,
            premium: 66650670505745287797,
            buffer: 0.5e18,
            gamma: 0.002e18,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }
}

/// @notice The pending-loss record across an upgrade that shortens its window
contract CoreUpgradePendingLossTest is PendingLossFixture {
    function setUp() public override {
        super.setUp();
        _openNgn();
    }

    function test_upgrade_aShorterPendingLossWindowClosesAtTheNextRaise() public {
        uint256 stamp = _leavePending();
        vm.warp(stamp + 2 days);
        keeper.markYield();
        assertFalse(meta.currency(id).terminated, "inside the old window");

        MetaVifi.TerminationParams memory termination = _terminationParams();
        termination.pendingLossWindow = 1 days;
        CoreNext.Limits memory limits =
            CoreNext.Limits({pauseMax: PAUSE_MAX, defendWindow: DEFEND_WINDOW, termination: termination});
        meta.upgradeToAndCall(address(new CoreNext(address(governance), limits, address(this))), "");
        assertFalse(meta.currency(id).terminated, "the upgrade itself closes nothing");

        keeper.markYield();
        assertTrue(meta.currency(id).terminated, "the next raise reads the record against the shorter window");
    }
}
