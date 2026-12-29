// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {AYC_WRITE_GAS_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {BaseAYCAdapterHarness} from "test/utils/BaseAYCAdapterHarness.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {AYC_KEEP_EXPOSURE_CAP, AYC_KEEP_GAS_CAP, IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {Errors} from "src/utils/Errors.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";

/// @notice Canon's admission timelock and Guardian veto, driven end to end against a real core:
/// schedule, refuse early, execute late, expire, and cancel mid-window.
/// @dev THIS SUITE EXISTS TO PROVE D70, WHICH IS THE LOAD-BEARING CLAIM OF THE WHOLE MILESTONE.
/// `MetaVifi` is not `AccessManaged` and performs no `consumeScheduledOp` handshake -- its gate
/// is one `require(immediate)`. The reason that is sufficient is `AccessManager.canCall`
/// returning `immediate = true` when the caller is the manager itself mid-`execute`
/// (`AccessManager.sol:147-150`). If that reading were wrong, every scheduled governance action
/// in the protocol would revert, and NOTHING ELSE IN THE SUITE WOULD NOTICE: every other test
/// runs at a zero delay, where the instant path is the only path.
/// @dev IT IS THE ONLY SUITE WITH A NON-ZERO EXECUTION DELAY. `ForkFixture` builds every other
/// core at zero, which is what `config.toml` says and what a testnet deploys, and
/// a zero delay keeps every gate but no timelock, so it is an enforcement surface rather than a
/// threat model. Here the delay is real, so the queue is real.
contract GovernanceDelayTest is ForkFixture {
    MetaVifi internal meta;

    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");

    /// @dev Canon's admission timelock AND its Guardian veto window, which are one number (D72):
    /// with the queue rented, `cancel()` is available for the whole scheduled period.
    uint32 internal constant CURATOR_DELAY = 2 days;

    /// @dev Canon's execution window: how long a valid operation stays executable.
    uint32 internal constant EXECUTION_WINDOW = 1 days;

    function setUp() public override {
        super.setUp();

        governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: admin, owner: owner, curator: curator, allocator: allocator, guardian: guardian
            }),
            VifiGovernance.Delays({curator: CURATOR_DELAY, grant: CURATOR_DELAY}),
            EXECUTION_WINDOW
        );
        meta = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
                        Addresses.USDC,
                        Addresses.POOL_MANAGER,
                        RR_MAX,
                        address(governance),
                        PAUSE_MAX,
                        DEFEND_WINDOW,
                        DEFEND_CAP_BPS,
                        _terminationParams(),
                        address(this)
                    )
                ),
                _rampParams()
            )
        );

        vm.prank(admin);
        governance.bindMetaVifi(address(meta));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The delay, enforced                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A delayed role cannot act directly, and the core says so with the same error it uses
    /// for an unappointed caller. That collapse is deliberate: `canCall` reports
    /// `immediate = false` for both "you may not" and "you may, but only through the queue", and
    /// the core holds no queue of its own, so the instruction in either case is the same.
    function test_delayedCurator_cannotCallDirectly() public {
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.listAdapter.selector)
        );
        meta.listAdapter(
            makeAddr("adapter"),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    /// @dev Executing before the delay has elapsed is refused by the QUEUE, not by the core --
    /// the call never reaches `MetaVifi` at all.
    function test_schedule_executeIsRefusedBeforeTheDelayElapses() public {
        bytes memory data = _setAdapterCall(_testAdapter());

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerNotReady.selector, _opId(curator, address(meta), data))
        );
        governance.execute(address(meta), data);
    }

    /// @dev THE ONE THAT PROVES D70. After the delay, `execute` reaches the core, the core asks
    /// `canCall` with `msg.sender == address(governance)`, and gets `immediate = true` because
    /// the manager is mid-`execute` and the execution identifier matches. No handshake, no
    /// `AccessManaged`, no `setAuthority`. The adapter really is bound at the end.
    function test_schedule_executesAfterTheDelayAndReachesTheCore() public {
        address adapter = _testAdapter();
        bytes memory data = _setAdapterCall(adapter);

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        vm.warp(block.timestamp + CURATOR_DELAY);

        vm.prank(curator);
        governance.execute(address(meta), data);

        assertEq(meta.adapters(0), adapter, "the scheduled call landed on the core");
    }

    /// @dev The boundary: one second early still fails, which is what proves the test above
    /// measured the delay rather than the warp.
    function test_schedule_isRefusedOneSecondEarly() public {
        bytes memory data = _setAdapterCall(_testAdapter());

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        vm.warp(block.timestamp + CURATOR_DELAY - 1);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerNotReady.selector, _opId(curator, address(meta), data))
        );
        governance.execute(address(meta), data);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The execution window, and the veto             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev D73: canon's `validAt..validAt+1d` window is `expiration()` overridden, and here it
    /// is that override doing the work. Past the window the operation is stale and cannot be
    /// executed -- which is the whole `submitAction`/pending-row/staleness design canon printed,
    /// obtained by returning a constructor immutable from one `view`.
    function test_schedule_expiresPastTheExecutionWindow() public {
        bytes memory data = _setAdapterCall(_testAdapter());

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        // Valid at `CURATOR_DELAY`, executable for `EXECUTION_WINDOW` after that, and stale from
        // the instant the window closes.
        vm.warp(block.timestamp + CURATOR_DELAY + EXECUTION_WINDOW);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerExpired.selector, _opId(curator, address(meta), data))
        );
        governance.execute(address(meta), data);

        assertEq(meta.adapterCount(), 0, "nothing reached the core");
    }

    /// @dev And it IS executable inside the window rather than only at its first instant, which
    /// is what makes the expiry above a window and not an appointment.
    function test_schedule_executesAnywhereInsideTheWindow() public {
        address adapter = _testAdapter();
        bytes memory data = _setAdapterCall(adapter);

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        vm.warp(block.timestamp + CURATOR_DELAY + EXECUTION_WINDOW - 1);

        vm.prank(curator);
        governance.execute(address(meta), data);
        assertEq(meta.adapters(0), adapter, "still executable one second before expiry");
    }

    /// @dev CANON'S VETO, AND IT IS LITERALLY `cancel()`. The Guardian is wired as
    /// `AccessManager`'s role guardian over the Curator, so it may cancel anything the Curator
    /// has queued, for the whole scheduled period. That is why D72 collapses canon's admission
    /// timelock and its veto window into one number: with the queue rented, the delay IS the
    /// window in which the veto is available.
    function test_cancel_theGuardianVetoesAScheduledCall() public {
        bytes memory data = _setAdapterCall(_testAdapter());

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        vm.prank(guardian);
        governance.cancel(curator, address(meta), data);

        vm.warp(block.timestamp + CURATOR_DELAY);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotScheduled.selector, _opId(curator, address(meta), data)
            )
        );
        governance.execute(address(meta), data);

        assertEq(meta.adapterCount(), 0, "the veto held");
    }

    /// @dev The veto is available MID-WINDOW and not only at the moment of scheduling, which is
    /// the property that makes the delay a review period rather than a formality.
    function test_cancel_worksPartWayThroughTheDelay() public {
        bytes memory data = _setAdapterCall(_testAdapter());

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        vm.warp(block.timestamp + CURATOR_DELAY / 2);

        vm.prank(guardian);
        governance.cancel(curator, address(meta), data);

        vm.warp(block.timestamp + CURATOR_DELAY);

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotScheduled.selector, _opId(curator, address(meta), data)
            )
        );
        governance.execute(address(meta), data);
    }

    /// @dev And the veto is not open to just anyone. An unappointed address cannot cancel the
    /// Curator's queue -- a cancellable-by-anybody queue would be a denial of service on every
    /// governance action the protocol has.
    function test_cancel_refusesAnUnappointedCaller() public {
        address adapter = _testAdapter();
        bytes memory data = _setAdapterCall(adapter);

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerUnauthorizedCancel.selector, stranger, curator, address(meta), bytes4(data)
            )
        );
        governance.cancel(curator, address(meta), data);

        // And the operation survives the attempt, which is what proves the refusal was the
        // cancellation and not the schedule.
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(meta), data);
        assertEq(meta.adapters(0), adapter, "the queue survived");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Scope of the delay                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The delay is per ROLE HOLDER, not per selector, so a zero-delay role at a different
    /// door is unaffected by the Curator's timelock. Asserted because a gate that read one
    /// global delay would pass every test above and stop the Guardian acting in an emergency.
    function test_delay_doesNotReachTheZeroDelayGuardian() public {
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        assertTrue(_isPausedGlobal(meta), "the Guardian still acts instantly");
    }

    /// @dev Same for the Allocator, which this deployment gives no delay: canon's defend is a
    /// response to a move in the market and cannot wait out an admission timelock.
    function test_delay_doesNotReachTheZeroDelayAllocator() public {
        (bool immediate,) = governance.canCall(allocator, address(meta), MetaVifi.pushToHub.selector);
        assertTrue(immediate, "the Allocator acts instantly");

        (bool curatorImmediate,) = governance.canCall(curator, address(meta), MetaVifi.listAdapter.selector);
        assertFalse(curatorImmediate, "while the Curator is queued");
    }

    /// @dev The delay reported by `hasRole` is the one the queue enforces. Read rather than
    /// assumed, so a constructor that silently dropped the configured delay fails here.
    function test_delay_isTheConfiguredOne() public view {
        (bool isMember, uint32 delay) = governance.hasRole(governance.CURATOR_ROLE(), curator);
        assertTrue(isMember, "appointed");
        assertEq(delay, CURATOR_DELAY, "and delayed by exactly the configured span");
    }

    /*  fixture  */

    /// @dev The calldata the queue carries. `setAdapter` is the Curator door chosen because its
    /// effect is one readable pointer -- `meta.adapter()` -- so every test above can assert
    /// whether the scheduled call actually landed rather than only whether it reverted.
    function _setAdapterCall(address adapter) internal pure returns (bytes memory) {
        return abi.encodeCall(
            MetaVifi.listAdapter,
            (
                adapter,
                DataTypes.AdmissionParams(
                    type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
                )
            )
        );
    }

    /// @dev The id the queue files an operation under, for the error the queue raises about it.
    function _opId(address caller, address target, bytes memory data) internal pure returns (bytes32) {
        return keccak256(abi.encode(caller, target, data));
    }

    function _testAdapter() internal returns (address) {
        return address(new BaseAYCAdapterHarness(address(meta), Addresses.USDC));
    }

    function test_submitAdapter_queuesCuratorAdmissionAndExecutesAfterDelay() public {
        ERC4626Adapter venue = Deploy.aycAdapter(meta, Addresses.MORPHO_PRIME_USDC);
        DataTypes.AdmissionParams memory params = DataTypes.AdmissionParams(
            25_000e6, 500, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
        );
        SafeBatch.Call[] memory calls = Deploy.listAdapterCall(meta, venue, params);

        vm.startPrank(curator);
        (bytes32 operationId,) = governance.schedule(calls[0].to, calls[0].data, 0);
        vm.stopPrank();
        assertTrue(operationId != bytes32(0));
        assertEq(meta.adapterCount(), 0);
        vm.startPrank(curator);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerNotReady.selector, operationId));
        governance.execute(calls[0].to, calls[0].data);
        vm.stopPrank();
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.startPrank(curator);
        governance.execute(calls[0].to, calls[0].data);
        vm.stopPrank();
        assertEq(meta.adapters(0), address(venue));
        assertEq(meta.admissionParams(address(venue)).exposureCap, 25_000e6);
        assertEq(meta.admissionParams(address(venue)).maxGainBps, 500);
        assertEq(meta.admissionParams(address(venue)).maxAge, 21 days);
    }

    function test_delistAdapter_queuesCuratorRemovalAndExecutesAfterDelay() public {
        address venue = _testAdapter();
        bytes memory listing = _setAdapterCall(venue);
        vm.prank(curator);
        governance.schedule(address(meta), listing, 0);
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(meta), listing);
        SafeBatch.Call[] memory calls = Deploy.delistAdapterCall(meta, venue);

        vm.prank(curator);
        governance.schedule(calls[0].to, calls[0].data, 0);
        assertEq(meta.adapterCount(), 1, "still listed while queued");
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(calls[0].to, calls[0].data);
        assertEq(meta.adapterCount(), 0);
    }

    function test_stepAdapterCap_queuesCuratorCutAndExecutesAfterDelay() public {
        address venue = _testAdapter();
        bytes memory listing = _setAdapterCall(venue);
        vm.prank(curator);
        governance.schedule(address(meta), listing, 0);
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(meta), listing);
        SafeBatch.Call[] memory calls =
            Deploy.stepAdapterCapCall(meta, venue, 10_000e6, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);

        vm.prank(curator);
        governance.schedule(calls[0].to, calls[0].data, 0);
        assertEq(meta.admissionParams(venue).exposureCap, type(uint256).max, "unchanged while queued");
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(calls[0].to, calls[0].data);
        assertEq(meta.admissionParams(venue).exposureCap, 10_000e6);
    }

    /// @dev The theta floor setter takes the Curator's delay like the other Curator calls: the Curator, the Owner,
    /// the Admin, the Allocator, the Guardian and a stranger are all refused when they call it directly
    function test_setThetaMin_noOneCanCallItDirectly() public {
        address[6] memory callers = [curator, owner, admin, allocator, guardian, makeAddr("stranger")];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, callers[i], MetaVifi.setThetaMin.selector)
            );
            meta.setThetaMin(keccak256("NGN"), 0.2e18);
        }
    }

    function test_setThetaMin_onlyTheCuratorCanScheduleIt() public {
        SafeBatch.Call[] memory calls = Deploy.setThetaMinCall(meta, keccak256("NGN"), 0.2e18);
        address[4] memory callers = [owner, admin, allocator, makeAddr("stranger")];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(
                    IAccessManager.AccessManagerUnauthorizedCall.selector,
                    callers[i],
                    calls[0].to,
                    bytes4(calls[0].data)
                )
            );
            governance.schedule(calls[0].to, calls[0].data, 0);
        }
        vm.prank(curator);
        governance.schedule(calls[0].to, calls[0].data, 0);
    }

    /// @dev A scheduled change is refused one second early, and after the delay it reaches the core, which names the
    /// currency it does not know: the queue got through and the core's own check was what stopped it
    function test_setThetaMin_aScheduledCallReachesTheCoreAfterTheDelay() public {
        bytes32 id = keccak256("NGN");
        SafeBatch.Call[] memory calls = Deploy.setThetaMinCall(meta, id, 0.2e18);
        vm.prank(curator);
        governance.schedule(calls[0].to, calls[0].data, 0);

        vm.warp(block.timestamp + CURATOR_DELAY - 1);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotReady.selector, _opId(curator, calls[0].to, calls[0].data)
            )
        );
        governance.execute(calls[0].to, calls[0].data);

        vm.warp(block.timestamp + 1);
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        governance.execute(calls[0].to, calls[0].data);
    }

    /// @dev The Guardian cancels the scheduled change inside the Curator's delay, and it can no longer run
    function test_setThetaMin_theGuardianVetoCancelsIt() public {
        SafeBatch.Call[] memory calls = Deploy.setThetaMinCall(meta, keccak256("NGN"), 0.2e18);
        vm.prank(curator);
        governance.schedule(calls[0].to, calls[0].data, 0);

        vm.prank(guardian);
        governance.cancel(curator, calls[0].to, calls[0].data);

        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotScheduled.selector, _opId(curator, calls[0].to, calls[0].data)
            )
        );
        governance.execute(calls[0].to, calls[0].data);
    }

    /// @dev The call to schedule, with its target, value and calldata checked against calldata written out here, so a
    /// helper that encoded another function would fail at once
    function _alphaCall(bytes32 ccy, uint256 alphaBps) internal view returns (bytes memory data) {
        SafeBatch.Call[] memory calls = Deploy.setAlphaBpsCall(meta, ccy, alphaBps);
        assertEq(calls.length, 1, "one call");
        assertEq(calls[0].to, address(meta), "aimed at the core");
        assertEq(calls[0].value, 0, "no value");
        data = calls[0].data;
        assertEq(data, abi.encodeWithSelector(MetaVifi.setAlphaBps.selector, ccy, alphaBps), "the call is setAlphaBps");
    }

    /// @dev The fee split setter takes the Curator's delay: the Curator, the Owner, the Admin, the Allocator, the
    /// Guardian and a stranger are all refused when they call it directly
    function test_setAlphaBps_noOneCanCallItDirectly() public {
        address[6] memory callers = [curator, owner, admin, allocator, guardian, makeAddr("stranger")];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, callers[i], MetaVifi.setAlphaBps.selector)
            );
            meta.setAlphaBps(keccak256("NGN"), 5_000);
        }
    }

    function test_setAlphaBps_onlyTheCuratorCanScheduleIt() public {
        bytes memory data = _alphaCall(keccak256("NGN"), 5_000);
        address[4] memory callers = [owner, admin, allocator, makeAddr("stranger")];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(
                    IAccessManager.AccessManagerUnauthorizedCall.selector, callers[i], address(meta), bytes4(data)
                )
            );
            governance.schedule(address(meta), data, 0);
        }
        vm.prank(curator);
        governance.schedule(address(meta), data, 0);
    }

    /// @dev A scheduled change is refused one second early, and after the delay it reaches the core, which names the
    /// currency it does not know: the queue got through and the core's own check was what stopped it
    function test_setAlphaBps_aScheduledCallReachesTheCoreAfterTheDelay() public {
        bytes32 id = keccak256("NGN");
        bytes memory data = _alphaCall(id, 5_000);
        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        vm.warp(block.timestamp + CURATOR_DELAY - 1);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerNotReady.selector, _opId(curator, address(meta), data))
        );
        governance.execute(address(meta), data);

        vm.warp(block.timestamp + 1);
        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        governance.execute(address(meta), data);
    }

    /// @dev The Guardian cancels the scheduled change inside the Curator's delay, and it can no longer run
    function test_setAlphaBps_theGuardianVetoCancelsIt() public {
        bytes memory data = _alphaCall(keccak256("NGN"), 5_000);
        vm.prank(curator);
        governance.schedule(address(meta), data, 0);

        vm.prank(guardian);
        governance.cancel(curator, address(meta), data);

        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotScheduled.selector, _opId(curator, address(meta), data)
            )
        );
        governance.execute(address(meta), data);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The venue gas caps on stepAdapterCap           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _listedVenue() internal returns (address venue) {
        venue = _testAdapter();
        bytes memory listing = _setAdapterCall(venue);
        vm.prank(curator);
        governance.schedule(address(meta), listing, 0);
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(meta), listing);
    }

    function _raiseData(address venue, uint256 readGas, uint256 writeGas) internal view returns (bytes memory) {
        return Deploy.stepAdapterCapCall(meta, venue, AYC_KEEP_EXPOSURE_CAP, readGas, writeGas)[0].data;
    }

    /// @dev Only the Curator, through the queue, can raise a venue's gas caps. A direct call from the Curator, the
    /// Owner, the Admin or a stranger is refused by the core with the selector named
    function test_stepAdapterCapGas_noOneCanCallItDirectly() public {
        address venue = _listedVenue();
        address[4] memory callers = [curator, owner, admin, makeAddr("stranger")];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(
                    Errors.Core__NotAuthorized.selector, callers[i], MetaVifi.stepAdapterCap.selector
                )
            );
            meta.stepAdapterCap(venue, AYC_KEEP_EXPOSURE_CAP, 450_000, 900_000);
        }
        assertEq(meta.admissionParams(venue).readGas, TEST_READ_GAS, "nothing moved");
    }

    /// @dev The queue itself refuses every role but the Curator: the Owner, the Admin, the Allocator and a stranger
    /// cannot schedule the call
    function test_stepAdapterCapGas_onlyTheCuratorCanScheduleIt() public {
        address venue = _listedVenue();
        bytes memory data = _raiseData(venue, 450_000, 900_000);
        address[4] memory callers = [owner, admin, allocator, makeAddr("stranger")];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(
                    IAccessManager.AccessManagerUnauthorizedCall.selector, callers[i], address(meta), bytes4(data)
                )
            );
            governance.schedule(address(meta), data, 0);
        }
    }

    function test_stepAdapterCapGas_queuesCuratorRaiseAndExecutesAfterDelay() public {
        address venue = _listedVenue();
        bytes memory data = _raiseData(venue, 450_000, 900_000);

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);
        assertEq(meta.admissionParams(venue).readGas, TEST_READ_GAS, "unchanged while queued");

        vm.warp(block.timestamp + CURATOR_DELAY - 1);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerNotReady.selector, _opId(curator, address(meta), data))
        );
        governance.execute(address(meta), data);

        vm.warp(block.timestamp + 1);
        vm.expectEmit(true, false, false, true, address(meta));
        emit IAYCRegistry.AdapterGasCapsRaised(venue, TEST_READ_GAS, 450_000, TEST_WRITE_GAS, 900_000);
        vm.prank(curator);
        governance.execute(address(meta), data);
        assertEq(meta.admissionParams(venue).readGas, 450_000);
        assertEq(meta.admissionParams(venue).writeGas, 900_000);
    }

    /// @dev The Guardian's veto cancels a queued raise, and the raise cannot be executed afterwards
    function test_stepAdapterCapGas_theGuardianVetoCancelsIt() public {
        address venue = _listedVenue();
        bytes memory data = _raiseData(venue, 450_000, 900_000);

        vm.prank(curator);
        governance.schedule(address(meta), data, 0);
        vm.prank(guardian);
        governance.cancel(curator, address(meta), data);

        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotScheduled.selector, _opId(curator, address(meta), data)
            )
        );
        governance.execute(address(meta), data);
        assertEq(meta.admissionParams(venue).readGas, TEST_READ_GAS, "the veto held");
    }

    /// @dev A queued call that would lower a cap reverts when it runs, so a raise-only door stays raise-only
    /// through the queue
    function test_stepAdapterCapGas_aLoweringRevertsWhenExecuted() public {
        address venue = _listedVenue();
        bytes memory raise = _raiseData(venue, 450_000, 900_000);
        vm.prank(curator);
        governance.schedule(address(meta), raise, 0);
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(meta), raise);

        bytes memory lower = _raiseData(venue, 400_000, 900_000);
        vm.prank(curator);
        governance.schedule(address(meta), lower, 0);
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.AYC__GasCapLowered.selector, venue, 450_000, 900_000, 400_000, 900_000)
        );
        governance.execute(address(meta), lower);
    }

    /// @dev A raise of one venue to both maxima fits alone, so it passes when nothing else is listed
    function test_stepAdapterCapGas_aLargeReadRaiseOfTheOnlyVenueFits() public {
        address venue = _listedVenue();
        bytes memory data = _raiseData(venue, 900_000, AYC_WRITE_GAS_MAX);
        vm.prank(curator);
        governance.schedule(address(meta), data, 0);
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(meta), data);
        assertEq(meta.admissionParams(venue).readGas, 900_000);
        assertEq(meta.admissionParams(venue).writeGas, AYC_WRITE_GAS_MAX);
    }

    /// @dev The one-transaction bound is checked when the raise runs. A raise of the first venue to a read cap of
    /// 900,000 that fitted alone when it was scheduled reverts when a listing that landed in between leaves two
    /// venues, which need 20,370,004 gas against 16,777,216
    function test_stepAdapterCapGas_theBoundIsCheckedAgainWhenItRunsAfterAListingLands() public {
        address venue = _listedVenue();
        bytes memory raise = _raiseData(venue, 900_000, AYC_WRITE_GAS_MAX);
        vm.prank(curator);
        governance.schedule(address(meta), raise, 0);

        bytes memory listing = abi.encodeCall(
            MetaVifi.listAdapter,
            (
                _testAdapter(),
                DataTypes.AdmissionParams(0, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
            )
        );
        vm.prank(curator);
        governance.schedule(address(meta), listing, 0);
        vm.warp(block.timestamp + CURATOR_DELAY);
        vm.prank(curator);
        governance.execute(address(meta), listing);
        assertEq(meta.adapterCount(), 2);

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__GasBudgetTooLarge.selector, 20_370_004, 16_777_216));
        governance.execute(address(meta), raise);
        assertEq(meta.admissionParams(venue).readGas, TEST_READ_GAS, "nothing moved");
    }
}
