// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ProposeSetRoleDelays} from "script/propose/ProposeSetRoleDelays.s.sol";

/// @dev The one thing the proposal asks of the core: where its governance is.
contract CoreGovernanceStub {
    address public governance;

    constructor(address governance_) {
        governance = governance_;
    }
}

/// @dev Exposes the helpers' reverts to `expectRevert`.
contract RoleDelaysWrapper {
    function curatorDelayCalls(VifiGovernance gov, address curator, uint32 delay)
        external
        view
        returns (SafeBatch.Call[] memory)
    {
        return Deploy.curatorDelayCalls(gov, curator, delay);
    }
}

/// @notice The Owner and Admin steps that set the role delays after genesis: the calls the helpers build, what
/// they do on a real `VifiGovernance` at genesis delays of zero, and the proposal script around them. No fork.
contract RoleDelaysTest is Test {
    bytes4 internal constant CURATOR_DELAY_ABOVE_MAX =
        bytes4(keccak256("Governance__CuratorDelayAboveMax(uint256,uint256)"));
    uint32 internal constant CURATOR_DELAY = 1 days;
    uint32 internal constant GRANT_DELAY = 2 days;
    uint32 internal constant LARGE_GRANT_DELAY = 14 days;
    uint32 internal constant OZ_MIN_SETBACK = 5 days;

    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");

    VifiGovernance internal gov;
    RoleDelaysWrapper internal wrapper;

    function setUp() public {
        wrapper = new RoleDelaysWrapper();
        gov = _genesis(_appointment());
    }

    function _appointment() internal view returns (VifiGovernance.Appointment memory a) {
        a = VifiGovernance.Appointment({
            admin: admin, owner: owner, curator: curator, allocator: allocator, guardian: guardian
        });
    }

    /// @dev What genesis builds: every role and the role grant delay at zero.
    function _genesis(VifiGovernance.Appointment memory a) internal returns (VifiGovernance) {
        return new VifiGovernance(a, VifiGovernance.Delays({curator: 0, grant: 0}), 1 days);
    }

    function _send(address from, SafeBatch.Call[] memory calls) internal {
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(from);
            (bool ok, bytes memory ret) = calls[i].to.call{value: calls[i].value}(calls[i].data);
            if (!ok) {
                assembly ("memory-safe") {
                    revert(add(ret, 0x20), mload(ret))
                }
            }
        }
    }

    function _curatorDelay() internal view returns (uint32 current, uint32 pending, uint48 effect) {
        (, current, pending, effect) = gov.getAccess(gov.CURATOR_ROLE(), curator);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The Owner's Curator delay call                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One `grantRole` for the Curator at the target, sent to the governance with no value.
    function test_curatorDelayCalls_buildsOneGrantRoleCall() public view {
        SafeBatch.Call[] memory calls = Deploy.curatorDelayCalls(gov, curator, CURATOR_DELAY);
        assertEq(calls.length, 1, "one call");
        assertEq(calls[0].to, address(gov), "to the governance");
        assertEq(calls[0].value, 0, "no value");
        assertEq(
            calls[0].data,
            abi.encodeCall(IAccessManager.grantRole, (gov.CURATOR_ROLE(), curator, CURATOR_DELAY)),
            "grantRole(CURATOR_ROLE, curator, delay)"
        );
    }

    /// @dev An increase applies at once: the Curator carries the delay in the block the Owner's call lands.
    function test_curatorDelayCalls_anIncreaseAppliesAtOnce() public {
        _send(owner, Deploy.curatorDelayCalls(gov, curator, CURATOR_DELAY));
        (uint32 current, uint32 pending,) = _curatorDelay();
        assertEq(current, CURATOR_DELAY, "applied at once");
        assertEq(pending, 0, "and nothing pending");
    }

    /// @dev The Admin cannot send it and a stranger cannot either: the Owner administers the Curator role.
    function test_curatorDelayCalls_onlyTheOwnerCanSendIt() public {
        uint64 curatorRole = gov.CURATOR_ROLE();
        uint64 ownerRole = gov.OWNER_ROLE();
        address[2] memory senders = [admin, makeAddr("stranger")];
        for (uint256 i = 0; i < senders.length; i++) {
            vm.expectRevert(
                abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, senders[i], ownerRole)
            );
            vm.prank(senders[i]);
            gov.grantRole(curatorRole, curator, CURATOR_DELAY);
        }
    }

    /// @dev A role already at the target needs no call.
    function test_curatorDelayCalls_isEmptyAtTheTarget() public {
        assertEq(Deploy.curatorDelayCalls(gov, curator, 0).length, 0, "genesis reads zero");
        _send(owner, Deploy.curatorDelayCalls(gov, curator, CURATOR_DELAY));
        assertEq(Deploy.curatorDelayCalls(gov, curator, CURATOR_DELAY).length, 0, "and so does the set value");
    }

    /// @dev A cut applies after the difference, and a second proposal while it is pending builds nothing.
    function test_curatorDelayCalls_aCutIsPendingAndNotProposedTwice() public {
        _send(owner, Deploy.curatorDelayCalls(gov, curator, CURATOR_DELAY));
        SafeBatch.Call[] memory cut = Deploy.curatorDelayCalls(gov, curator, 0);
        assertEq(cut.length, 1, "a cut is a call");
        _send(owner, cut);

        (uint32 current, uint32 pending, uint48 effect) = _curatorDelay();
        assertEq(current, CURATOR_DELAY, "still in force");
        assertEq(pending, 0, "heading to zero");
        assertEq(effect, block.timestamp + CURATOR_DELAY, "after the difference");
        assertEq(Deploy.curatorDelayCalls(gov, curator, 0).length, 0, "not proposed again while pending");
        // A call back to the value in force replaces the pending cut at once.
        assertEq(Deploy.curatorDelayCalls(gov, curator, CURATOR_DELAY).length, 1, "a reversal is a call");

        vm.warp(block.timestamp + CURATOR_DELAY);
        (current,,) = _curatorDelay();
        assertEq(current, 0, "zero once the difference has passed");
    }

    /// @dev The contract's cap is the refusal, by name, and it shows when the Owner's call is simulated.
    function test_curatorDelayCalls_aDelayAboveTheCapRevertsByName() public {
        SafeBatch.Call[] memory calls = Deploy.curatorDelayCalls(gov, curator, 3 days + 1);
        vm.expectRevert(abi.encodeWithSelector(CURATOR_DELAY_ABOVE_MAX, uint256(3 days + 1), uint256(3 days)));
        _send(owner, calls);
    }

    function test_curatorDelayCalls_refusesAnAddressThatHoldsNoRole() public {
        vm.expectRevert(bytes("curator does not hold the role"));
        wrapper.curatorDelayCalls(gov, makeAddr("stranger"), CURATOR_DELAY);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The Admin's role grant delay calls             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_grantDelayCalls_buildsOneSetGrantDelayCallPerRole() public view {
        SafeBatch.Call[] memory calls = Deploy.grantDelayCalls(gov, GRANT_DELAY);
        uint64[5] memory roles =
            [gov.ADMIN_ROLE(), gov.OWNER_ROLE(), gov.CURATOR_ROLE(), gov.ALLOCATOR_ROLE(), gov.GUARDIAN_ROLE()];
        assertEq(calls.length, roles.length, "all five roles");
        for (uint256 i = 0; i < roles.length; i++) {
            assertEq(calls[i].to, address(gov), "to the governance");
            assertEq(calls[i].value, 0, "no value");
            assertEq(
                calls[i].data, abi.encodeCall(IAccessManager.setGrantDelay, (roles[i], GRANT_DELAY)), "setGrantDelay"
            );
        }
    }

    /// @dev The change reads zero until OpenZeppelin's five days have passed, then the target.
    function test_grantDelayCalls_applyFiveDaysAfterTheAdminSendsThem() public {
        _send(admin, Deploy.grantDelayCalls(gov, GRANT_DELAY));
        uint64 curatorRole = gov.CURATOR_ROLE();
        assertEq(gov.getRoleGrantDelay(curatorRole), 0, "zero at first");
        vm.warp(block.timestamp + OZ_MIN_SETBACK - 1);
        assertEq(gov.getRoleGrantDelay(curatorRole), 0, "zero one second before");
        vm.warp(block.timestamp + 1);
        assertEq(gov.getRoleGrantDelay(curatorRole), GRANT_DELAY, "the target after five days");
        assertEq(Deploy.grantDelayCalls(gov, GRANT_DELAY).length, 0, "and nothing left to propose");
    }

    /// @dev The Owner has no door on the role grant delay: it is the Admin's.
    function test_grantDelayCalls_theOwnerCannotSendThem() public {
        uint64 curatorRole = gov.CURATOR_ROLE();
        uint64 adminRole = gov.ADMIN_ROLE();
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, owner, adminRole)
        );
        vm.prank(owner);
        gov.setGrantDelay(curatorRole, GRANT_DELAY);
    }

    /// @dev Only a role that differs from the target is proposed.
    function test_grantDelayCalls_leavesOutARoleAlreadyAtTheTarget() public {
        uint64 guardianRole = gov.GUARDIAN_ROLE();
        vm.prank(admin);
        gov.setGrantDelay(guardianRole, GRANT_DELAY);
        vm.warp(block.timestamp + OZ_MIN_SETBACK);
        SafeBatch.Call[] memory calls = Deploy.grantDelayCalls(gov, GRANT_DELAY);
        assertEq(calls.length, 4, "the Guardian is left out");
        for (uint256 i = 0; i < calls.length; i++) {
            assertTrue(
                keccak256(calls[i].data)
                    != keccak256(abi.encodeCall(IAccessManager.setGrantDelay, (gov.GUARDIAN_ROLE(), GRANT_DELAY))),
                "no call for the Guardian"
            );
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The proposal script                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A governance appointed to the Base Sepolia holders in `config.toml`, run through the proposal.
    function _sepoliaGovernance() internal returns (VifiGovernance g, address metaVifi) {
        vm.chainId(Addresses.BASE_SEPOLIA);
        g = _genesis(Deploy.resolveGovernance(vm.readFile("config.toml"), Addresses.BASE_SEPOLIA));
        metaVifi = address(new CoreGovernanceStub(address(g)));
    }

    /// @dev The Owner's batch is the one grantRole call, the Admin's is five setGrantDelay calls, and the
    /// simulation leaves the Curator at the delay. The tests read the batches the run returns: the files they
    /// are also written to are shared by every test in the suite, which forge runs in parallel.
    function test_proposal_buildsTheOwnerBatchAndTheAdminBatch() public {
        (VifiGovernance g, address metaVifi) = _sepoliaGovernance();
        VifiGovernance.Appointment memory holders = Deploy.resolveGovernance(vm.readFile("config.toml"), block.chainid);

        (SafeBatch.Call[] memory ownerCalls, SafeBatch.Call[] memory adminCalls) =
            new ProposeSetRoleDelays().run(metaVifi, CURATOR_DELAY, GRANT_DELAY);

        (, uint32 current,,) = g.getAccess(g.CURATOR_ROLE(), holders.curator);
        assertEq(current, CURATOR_DELAY, "the simulation left the Curator at the delay");

        assertEq(ownerCalls.length, 1, "one Owner call");
        assertEq(ownerCalls[0].to, address(g), "to the governance");
        assertEq(
            ownerCalls[0].data,
            abi.encodeCall(IAccessManager.grantRole, (g.CURATOR_ROLE(), holders.curator, CURATOR_DELAY)),
            "grantRole for the Curator"
        );

        assertEq(adminCalls.length, 5, "five Admin calls");
        assertEq(
            adminCalls[0].data,
            abi.encodeCall(IAccessManager.setGrantDelay, (g.ADMIN_ROLE(), GRANT_DELAY)),
            "setGrantDelay for the first role"
        );
    }

    /// @dev A forge script run on a fork charges the gas of a call to the pranked sender, and a Safe holds no ETH
    /// of its own, so the Admin step reverted with empty data on Base Sepolia while every test, which runs at
    /// gas price zero, passed. The proposal now tops up each Safe it sends as, so the call has gas to spend.
    function test_proposal_topsUpTheSafesItSimulatesAs() public {
        (, address metaVifi) = _sepoliaGovernance();
        VifiGovernance.Appointment memory holders = Deploy.resolveGovernance(vm.readFile("config.toml"), block.chainid);
        assertEq(holders.admin.balance, 0, "the Admin Safe starts empty");
        assertEq(holders.owner.balance, 0, "and so does the Owner Safe");

        new ProposeSetRoleDelays().run(metaVifi, CURATOR_DELAY, GRANT_DELAY);

        assertGt(holders.admin.balance, 0, "the Admin Safe can pay for its simulated calls");
        assertGt(holders.owner.balance, 0, "and so can the Owner Safe");
    }

    /// @dev A role grant delay of zero on a table at zero builds no Admin batch, and a run with nothing left to
    /// change stops by name.
    function test_proposal_leavesOutABatchWithNothingToChangeAndStopsWhenAllIsSet() public {
        (, address metaVifi) = _sepoliaGovernance();

        (SafeBatch.Call[] memory ownerCalls, SafeBatch.Call[] memory adminCalls) =
            new ProposeSetRoleDelays().run(metaVifi, CURATOR_DELAY, 0);
        assertEq(ownerCalls.length, 1, "the Owner batch is built");
        assertEq(adminCalls.length, 0, "no Admin batch at an unchanged role grant delay");

        ProposeSetRoleDelays script = new ProposeSetRoleDelays();
        vm.expectRevert(bytes("role delays: already at the targets"));
        script.run(metaVifi, CURATOR_DELAY, 0);
    }

    /// @dev The first run leaves the role grant delay pending for five days. A rerun inside that time has nothing
    /// to propose, so a signed duplicate cannot restart the five-day clock.
    function test_proposal_aRerunWhileTheGrantDelayIsPendingStopsWithNothingToPropose() public {
        (, address metaVifi) = _sepoliaGovernance();
        new ProposeSetRoleDelays().run(metaVifi, CURATOR_DELAY, GRANT_DELAY);

        vm.warp(vm.getBlockTimestamp() + OZ_MIN_SETBACK - 1);
        ProposeSetRoleDelays script = new ProposeSetRoleDelays();
        vm.expectRevert(bytes("role delays: already at the targets"));
        script.run(metaVifi, CURATOR_DELAY, GRANT_DELAY);
    }

    /// @dev A role that reads the target now but has another value pending is proposed, and the time the
    /// script warps through is not left behind.
    function test_proposal_proposesARoleWhoseInForceValueIsTheTargetButAnotherIsPending() public {
        (VifiGovernance g, address metaVifi) = _sepoliaGovernance();
        VifiGovernance.Appointment memory holders = Deploy.resolveGovernance(vm.readFile("config.toml"), block.chainid);
        new ProposeSetRoleDelays().run(metaVifi, CURATOR_DELAY, GRANT_DELAY);
        vm.warp(vm.getBlockTimestamp() + OZ_MIN_SETBACK);
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), GRANT_DELAY, "the target is in force");

        _send(holders.admin, Deploy.grantDelayCalls(g, GRANT_DELAY + 1 days));
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), GRANT_DELAY, "still the target in force");

        uint256 startedAt = vm.getBlockTimestamp();
        (SafeBatch.Call[] memory ownerCalls, SafeBatch.Call[] memory adminCalls) =
            new ProposeSetRoleDelays().run(metaVifi, CURATOR_DELAY, GRANT_DELAY);
        assertEq(vm.getBlockTimestamp(), startedAt, "the script leaves the clock where it found it");
        assertEq(ownerCalls.length, 0, "the Curator is already at its delay");
        assertEq(adminCalls.length, 5, "all five roles are proposed again");
        assertEq(
            adminCalls[0].data,
            abi.encodeCall(IAccessManager.setGrantDelay, (g.ADMIN_ROLE(), GRANT_DELAY)),
            "back to the target"
        );
    }

    /// @dev A cut of more than the minimum setback stays pending for the size of the cut, not five days. A rerun
    /// after five days still sees it pending and proposes nothing.
    function test_proposal_aRerunWhileALargeCutIsPendingStopsWithNothingToPropose() public {
        (VifiGovernance g, address metaVifi) = _sepoliaGovernance();
        VifiGovernance.Appointment memory holders = Deploy.resolveGovernance(vm.readFile("config.toml"), block.chainid);
        _send(holders.admin, Deploy.grantDelayCalls(g, LARGE_GRANT_DELAY));
        vm.warp(vm.getBlockTimestamp() + OZ_MIN_SETBACK);
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), LARGE_GRANT_DELAY, "the large delay is in force");

        (, SafeBatch.Call[] memory adminCalls) = new ProposeSetRoleDelays().run(metaVifi, CURATOR_DELAY, GRANT_DELAY);
        assertEq(adminCalls.length, 5, "the cut is proposed once");
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), LARGE_GRANT_DELAY, "and is still pending");

        vm.warp(vm.getBlockTimestamp() + OZ_MIN_SETBACK + 1);
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), LARGE_GRANT_DELAY, "pending past the minimum setback");
        ProposeSetRoleDelays script = new ProposeSetRoleDelays();
        vm.expectRevert(bytes("role delays: already at the targets"));
        script.run(metaVifi, CURATOR_DELAY, GRANT_DELAY);

        vm.warp(vm.getBlockTimestamp() + LARGE_GRANT_DELAY - GRANT_DELAY);
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), GRANT_DELAY, "the cut lands after its own size");
    }

    /// @dev The wait is the longer of the minimum setback and the largest role grant delay in force.
    function test_grantDelayWait_isTheLongerOfTheMinimumSetbackAndTheLargestDelayInForce() public {
        assertEq(Deploy.grantDelayWait(gov), OZ_MIN_SETBACK, "genesis: the minimum setback");
        uint64 guardianRole = gov.GUARDIAN_ROLE();
        uint64 ownerRole = gov.OWNER_ROLE();

        vm.prank(admin);
        gov.setGrantDelay(guardianRole, 1 days);
        vm.warp(vm.getBlockTimestamp() + OZ_MIN_SETBACK);
        assertEq(Deploy.grantDelayWait(gov), OZ_MIN_SETBACK, "a small delay leaves the minimum setback");

        vm.prank(admin);
        gov.setGrantDelay(ownerRole, LARGE_GRANT_DELAY);
        assertEq(Deploy.grantDelayWait(gov), OZ_MIN_SETBACK, "a pending delay is not in force");
        vm.warp(vm.getBlockTimestamp() + OZ_MIN_SETBACK);
        assertEq(Deploy.grantDelayWait(gov), LARGE_GRANT_DELAY, "a large delay in force sets the wait");
    }

    /// @dev A Curator delay above the compiled cap stops the run in the Owner simulation, by the contract's name.
    function test_proposal_refusesACuratorDelayAboveTheCap() public {
        (, address metaVifi) = _sepoliaGovernance();
        ProposeSetRoleDelays script = new ProposeSetRoleDelays();
        vm.expectRevert(abi.encodeWithSelector(CURATOR_DELAY_ABOVE_MAX, uint256(3 days + 1), uint256(3 days)));
        script.run(metaVifi, 3 days + 1, GRANT_DELAY);
    }

    /// @dev Base mainnet's holders are still the zero placeholder, so the proposal stops before it reads a role.
    function test_proposal_refusesBaseMainnetWhileTheSafesAreUnset() public {
        vm.chainId(Addresses.BASE);
        address metaVifi = address(new CoreGovernanceStub(address(gov)));
        ProposeSetRoleDelays script = new ProposeSetRoleDelays();
        vm.expectRevert(bytes("governance: zero holder"));
        script.run(metaVifi, CURATOR_DELAY, GRANT_DELAY);
    }
}
