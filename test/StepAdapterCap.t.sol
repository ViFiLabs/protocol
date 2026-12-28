// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";

/// @notice `stepAdapterCap` on the core: the compiled ramp initialize accepts, the Curator gate,
/// and the Curator delay. The ramp arithmetic itself is `test/lib/AycLibRamp.t.sol`.
/// @dev No fork. The core's constructor makes no external call, and the venues are mocks over a
/// mock USDC, so `setUp` skips the fixture's fork and keeps only its constants.
contract StepAdapterCapTest is ForkFixture {
    uint256 internal constant AUM = 1_000_000e6;
    uint256 internal constant STEP = 50_000e6; // 5% of AUM
    uint256 internal constant WINDOW = 7 days;
    uint32 internal constant CURATOR_DELAY = 2 days;

    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");

    AdapterAssetMock internal asset;
    MetaVifi internal meta;
    FaultyAYCAdapter internal venue;

    function setUp() public override {
        asset = new AdapterAssetMock();
        meta = _core(0, _rampParams());
        venue = new FaultyAYCAdapter(address(meta), address(asset));
        asset.mint(address(meta), AUM);
    }

    function _governance(uint32 curatorDelay) internal returns (VifiGovernance) {
        return new VifiGovernance(
            VifiGovernance.Appointment({
                admin: admin, owner: owner, curator: curator, allocator: allocator, guardian: guardian
            }),
            VifiGovernance.Delays({curator: curatorDelay, grant: 0}),
            1 days
        );
    }

    function _implementation(VifiGovernance gov) internal returns (address) {
        return address(
            new MetaVifi(
                address(asset),
                Addresses.POOL_MANAGER,
                RR_MAX,
                address(gov),
                PAUSE_MAX,
                DEFEND_WINDOW,
                DEFEND_CAP_BPS,
                _terminationParams(),
                address(this)
            )
        );
    }

    function _deploy(VifiGovernance gov, DataTypes.RampParams memory ramp) internal returns (MetaVifi) {
        return MetaVifi(CoreProxy.wrap(_implementation(gov), ramp));
    }

    function _core(uint32 curatorDelay, DataTypes.RampParams memory ramp) internal returns (MetaVifi metaVifi) {
        governance = _governance(curatorDelay);
        metaVifi = _deploy(governance, ramp);
        vm.prank(admin);
        governance.bindMetaVifi(address(metaVifi));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The compiled ramp                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _refused(uint256 initialBps, uint256 stepBps, uint256 ceilingBps, uint256 window) internal {
        address implementation = _implementation(_governance(0));
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__RampOutOfRange.selector, initialBps, stepBps, ceilingBps, window)
        );
        CoreProxy.wrap(implementation, DataTypes.RampParams(initialBps, stepBps, ceilingBps, window));
    }

    /// @dev Zero is what a missing config key parses to, so every field refuses it.
    function test_initialize_refusesARampOutsideTheCompiledRange() public {
        _refused(0, 500, 4_000, WINDOW);
        _refused(501, 500, 4_000, WINDOW);
        _refused(500, 0, 4_000, WINDOW);
        _refused(500, 501, 4_000, WINDOW);
        _refused(500, 500, 499, WINDOW);
        _refused(500, 500, 4_001, WINDOW);
        _refused(500, 500, 4_000, 0);
        _refused(500, 500, 4_000, 1 days - 1);
    }

    function test_initialize_acceptsTheCompiledBounds() public {
        _deploy(_governance(0), DataTypes.RampParams(500, 500, 4_000, 1 days));
        _deploy(_governance(0), DataTypes.RampParams(1, 1, 1, 1 days));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The gate                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Only the Curator steps a cap. The Owner appoints the Curator but does not act as one.
    function test_stepAdapterCap_refusesEveryRoleButTheCurator() public {
        address[4] memory callers = [makeAddr("stranger"), owner, allocator, guardian];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(
                    Errors.Core__NotAuthorized.selector, callers[i], MetaVifi.stepAdapterCap.selector
                )
            );
            meta.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        }
    }

    function test_stepAdapterCap_curatorStepsAndNoLedgerMoves() public {
        vm.prank(curator);
        meta.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        vm.warp(vm.getBlockTimestamp() + WINDOW);
        uint256 aU = meta.aU();
        uint256 marked = meta.aycMarked(address(venue));

        vm.expectEmit(true, false, false, true, address(meta));
        emit IAYCRegistry.AdapterCapStepped(address(venue), STEP);
        vm.prank(curator);
        meta.stepAdapterCap(address(venue), STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        vm.snapshotGasLastCall("stepAdapterCap");

        assertEq(meta.admissionParams(address(venue)).exposureCap, STEP);
        assertEq(meta.aU(), aU, "aU");
        assertEq(meta.aycMarked(address(venue)), marked, "aycMarked");
        assertEq(asset.balanceOf(address(meta)), AUM, "idle");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         The delay                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A delayed Curator cannot step directly or execute early. The step lands only after the
    /// delay, and the ramp window still runs from the listing.
    function test_stepAdapterCap_delayedCuratorGoesThroughTheQueue() public {
        MetaVifi delayed = _core(CURATOR_DELAY, _rampParams());
        FaultyAYCAdapter adapter = new FaultyAYCAdapter(address(delayed), address(asset));
        asset.mint(address(delayed), AUM);
        bytes memory list = abi.encodeCall(
            MetaVifi.listAdapter,
            (
                address(adapter),
                DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
            )
        );
        vm.prank(curator);
        governance.schedule(address(delayed), list, 0);
        vm.warp(vm.getBlockTimestamp() + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(delayed), list);
        vm.warp(vm.getBlockTimestamp() + WINDOW);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.stepAdapterCap.selector)
        );
        delayed.stepAdapterCap(address(adapter), STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        bytes memory step =
            abi.encodeCall(MetaVifi.stepAdapterCap, (address(adapter), STEP, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP));
        vm.prank(curator);
        governance.schedule(address(delayed), step, 0);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotReady.selector, keccak256(abi.encode(curator, address(delayed), step))
            )
        );
        governance.execute(address(delayed), step);

        vm.warp(vm.getBlockTimestamp() + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(delayed), step);
        assertEq(delayed.admissionParams(address(adapter)).exposureCap, STEP);
    }
}
