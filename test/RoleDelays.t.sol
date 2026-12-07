// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {Addresses} from "src/utils/Addresses.sol";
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

    /// @dev What genesis builds: every role and the grant delay at zero.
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
    /*                The Admin's grant delay calls               */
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

    /// @dev The Owner has no door on the grant delay: it is the Admin's.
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
    function _sepoliaGovernance() internal returns (VifiGovernance g, address core) {
        vm.chainId(Addresses.BASE_SEPOLIA);
        g = _genesis(Deploy.resolveGovernance(vm.readFile("config.toml"), Addresses.BASE_SEPOLIA));
        core = address(new CoreGovernanceStub(address(g)));
    }

    function _batchPath(string memory stem) internal view returns (string memory) {
        return string.concat("output/safe/", vm.toString(block.chainid), "/set-role-delays.", stem, ".json");
    }

    function _clearBatches() internal {
        if (vm.exists(_batchPath("owner"))) vm.removeFile(_batchPath("owner"));
        if (vm.exists(_batchPath("admin"))) vm.removeFile(_batchPath("admin"));
    }

    /// @dev The Owner's batch is the one grantRole call from the Owner Safe, the Admin's is five setGrantDelay
    /// calls from the Admin Safe, and the simulation leaves the Curator at the delay.
    function test_proposal_writesTheOwnerBatchAndTheAdminBatch() public {
        (VifiGovernance g, address core) = _sepoliaGovernance();
        VifiGovernance.Appointment memory holders = Deploy.resolveGovernance(vm.readFile("config.toml"), block.chainid);
        _clearBatches();

        new ProposeSetRoleDelays().run(core, CURATOR_DELAY, GRANT_DELAY);

        (, uint32 current,,) = g.getAccess(g.CURATOR_ROLE(), holders.curator);
        assertEq(current, CURATOR_DELAY, "the simulation left the Curator at the delay");

        string memory ownerJson = vm.readFile(_batchPath("owner"));
        assertEq(vm.parseJsonAddress(ownerJson, ".meta.createdFromSafeAddress"), holders.owner, "the Owner Safe");
        assertEq(
            vm.parseJsonBytes(ownerJson, ".transactions[0].data"),
            abi.encodeCall(IAccessManager.grantRole, (g.CURATOR_ROLE(), holders.curator, CURATOR_DELAY)),
            "grantRole for the Curator"
        );
        assertFalse(vm.keyExistsJson(ownerJson, ".transactions[1]"), "one call");

        string memory adminJson = vm.readFile(_batchPath("admin"));
        assertEq(vm.parseJsonAddress(adminJson, ".meta.createdFromSafeAddress"), holders.admin, "the Admin Safe");
        assertEq(
            vm.parseJsonBytes(adminJson, ".transactions[0].data"),
            abi.encodeCall(IAccessManager.setGrantDelay, (g.ADMIN_ROLE(), GRANT_DELAY)),
            "setGrantDelay for the first role"
        );
        assertTrue(vm.keyExistsJson(adminJson, ".transactions[4]"), "five calls");
        assertFalse(vm.keyExistsJson(adminJson, ".transactions[5]"), "and no more");
    }

    /// @dev A grant delay of zero on a table at zero writes no Admin batch, and a run with nothing left to
    /// change stops by name.
    function test_proposal_leavesOutABatchWithNothingToChangeAndStopsWhenAllIsSet() public {
        (, address core) = _sepoliaGovernance();
        _clearBatches();

        new ProposeSetRoleDelays().run(core, CURATOR_DELAY, 0);
        assertTrue(vm.exists(_batchPath("owner")), "the Owner batch is written");
        assertFalse(vm.exists(_batchPath("admin")), "no Admin batch at an unchanged grant delay");

        ProposeSetRoleDelays script = new ProposeSetRoleDelays();
        vm.expectRevert(bytes("role delays: already at the targets"));
        script.run(core, CURATOR_DELAY, 0);
    }

    /// @dev A Curator delay above the compiled cap stops the run in the Owner simulation, by the contract's name.
    function test_proposal_refusesACuratorDelayAboveTheCap() public {
        (, address core) = _sepoliaGovernance();
        ProposeSetRoleDelays script = new ProposeSetRoleDelays();
        vm.expectRevert(abi.encodeWithSelector(CURATOR_DELAY_ABOVE_MAX, uint256(3 days + 1), uint256(3 days)));
        script.run(core, 3 days + 1, GRANT_DELAY);
    }

    /// @dev Base mainnet's holders are still the zero placeholder, so the proposal stops before it reads a role.
    function test_proposal_refusesBaseMainnetWhileTheSafesAreUnset() public {
        vm.chainId(Addresses.BASE);
        address core = address(new CoreGovernanceStub(address(gov)));
        ProposeSetRoleDelays script = new ProposeSetRoleDelays();
        vm.expectRevert(bytes("governance: zero holder"));
        script.run(core, CURATOR_DELAY, GRANT_DELAY);
    }
}
