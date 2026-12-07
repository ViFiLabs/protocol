// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";

contract DepthFeeCoreStub {
    function depthNavCapBps() external pure returns (uint256) {
        return 10;
    }

    /// @dev The vault's fee setter reads the global pause, and a fresh core is not paused
    function pausedUntil() external pure returns (uint256) {
        return 0;
    }
}

/// @notice `VifiGovernance` on its own: the constructor's range, the five-role topology it wires,
/// and the execution window it overrides (D73). The gates those roles open live in
/// `test/GovernanceGates.t.sol`, which needs a fork and a whole protocol; nothing here does.
/// @dev EVERY ROLE IS HELD BY A DISTINCT ADDRESS HERE, and that is what gives the topology tests
/// their meaning. A suite where one address held all five roles would pass every "the Owner
/// cannot..." test by accident of the Admin standing behind it.
contract VifiGovernanceTest is Test {
    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");
    address internal stranger = makeAddr("stranger");

    uint32 internal constant EXPIRATION = 1 days; // canon's execution window

    /// @dev The longest execution delay a Curator grant may carry. The error is written as a signature, so the
    /// suite compiles against the code before it.
    uint32 internal constant CURATOR_DELAY_CEILING = 3 days;
    bytes4 internal constant CURATOR_DELAY_ABOVE_MAX =
        bytes4(keccak256("Governance__CuratorDelayAboveMax(uint256,uint256)"));

    /// @dev OpenZeppelin's `minSetback()`, inherited rather than overridden. Named here because
    /// the grant-delay tests have to wait it out, and the premise is pinned where it is used.
    uint32 internal constant OZ_MIN_SETBACK = 5 days;

    VifiGovernance internal governance;

    function setUp() public {
        governance = _deploy(_appointment(), _delays(), EXPIRATION);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Fixtures                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _appointment() internal view returns (VifiGovernance.Appointment memory a) {
        a.admin = admin;
        a.owner = owner;
        a.curator = curator;
        a.allocator = allocator;
        a.guardian = guardian;
    }

    /// @dev Both delays zero, which is what a testnet `[governance.<chainId>.delays]` says. The Curator's
    /// delay lifecycle is driven in `test/GovernanceDelay.t.sol`.
    function _delays() internal pure returns (VifiGovernance.Delays memory) {
        return VifiGovernance.Delays({curator: 0, grant: 0});
    }

    function _deploy(VifiGovernance.Appointment memory a, VifiGovernance.Delays memory d, uint32 expiration_)
        internal
        returns (VifiGovernance)
    {
        return new VifiGovernance(a, d, expiration_);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The constructor's refusals                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Zero is what a missing or misspelled `admission_execution` key parses to, and it is
    /// the one value that must never reach `expiration()`: a scheduled operation would expire in
    /// the same block it became valid, so the Curator could never execute anything it scheduled.
    function test_constructor_refusesZeroExpiration() public {
        vm.expectRevert(abi.encodeWithSelector(VifiGovernance.ExpirationOutOfRange.selector, uint32(0)));
        _deploy(_appointment(), _delays(), 0);
    }

    /// @dev Config may tighten the compiled ceiling, never loosen it (D77).
    function test_constructor_refusesExpirationPastTheCompiledCeiling() public {
        uint32 tooLong = uint32(7 days) + 1;
        vm.expectRevert(abi.encodeWithSelector(VifiGovernance.ExpirationOutOfRange.selector, tooLong));
        _deploy(_appointment(), _delays(), tooLong);
    }

    /// @dev The ceiling itself is admitted — the range is inclusive at the top.
    function test_constructor_admitsExpirationAtTheCompiledCeiling() public {
        VifiGovernance g = _deploy(_appointment(), _delays(), uint32(7 days));
        assertEq(g.expiration(), uint32(7 days), "expiration at the ceiling");
    }

    /// @dev The Admin arm of the zero-appointment guard lives in the RENTED constructor, not
    /// ours: `AccessManager` runs first and refuses a zero initial admin by its own name, so a
    /// `ZeroAppointment` clause for the Admin could never fire and there is none.
    function test_constructor_refusesAZeroAdminThroughTheRentedGuard() public {
        VifiGovernance.Appointment memory a = _appointment();
        a.admin = address(0);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerInvalidInitialAdmin.selector, address(0)));
        _deploy(a, _delays(), EXPIRATION);
    }

    /// @dev The four roles below the Admin are free operator inputs `AccessManager` accepts at
    /// zero. The Owner is in this list BECAUSE it stopped being the initial admin: the rented
    /// guard above no longer covers it, so it needs a clause of its own.
    function test_constructor_refusesAnyZeroAppointmentBelowTheAdmin() public {
        VifiGovernance.Appointment memory a = _appointment();
        a.owner = address(0);
        vm.expectRevert(VifiGovernance.ZeroAppointment.selector);
        _deploy(a, _delays(), EXPIRATION);

        a = _appointment();
        a.curator = address(0);
        vm.expectRevert(VifiGovernance.ZeroAppointment.selector);
        _deploy(a, _delays(), EXPIRATION);

        a = _appointment();
        a.allocator = address(0);
        vm.expectRevert(VifiGovernance.ZeroAppointment.selector);
        _deploy(a, _delays(), EXPIRATION);

        a = _appointment();
        a.guardian = address(0);
        vm.expectRevert(VifiGovernance.ZeroAppointment.selector);
        _deploy(a, _delays(), EXPIRATION);
    }

    /// @dev A venue's freeze is at least `CURATOR_DELAY_CEILING`, so a longer Curator delay would let a write-down
    /// scheduled at the start of a silence land after the price doors reopen.
    function test_constructor_refusesACuratorDelayAboveTheCeiling() public {
        uint32 tooLong = CURATOR_DELAY_CEILING + 1;
        vm.expectRevert(abi.encodeWithSelector(CURATOR_DELAY_ABOVE_MAX, tooLong, CURATOR_DELAY_CEILING));
        _deploy(_appointment(), VifiGovernance.Delays({curator: tooLong, grant: 0}), EXPIRATION);
    }

    function test_constructor_admitsACuratorDelayAtTheCeiling() public {
        VifiGovernance g =
            _deploy(_appointment(), VifiGovernance.Delays({curator: CURATOR_DELAY_CEILING, grant: 0}), EXPIRATION);
        (bool isMember, uint32 delay) = g.hasRole(g.CURATOR_ROLE(), curator);
        assertTrue(isMember, "seated");
        assertEq(delay, CURATOR_DELAY_CEILING, "at the ceiling");
    }

    /// @dev OpenZeppelin applies a re-grant's execution delay at once, with no setback, so the cap must hold on
    /// the re-grant path too, not only for a new member.
    function test_grantRole_refusesARegrantAboveTheCuratorCeiling() public {
        uint64 curatorRole = governance.CURATOR_ROLE();
        uint32 tooLong = CURATOR_DELAY_CEILING + 1;
        vm.expectRevert(abi.encodeWithSelector(CURATOR_DELAY_ABOVE_MAX, tooLong, CURATOR_DELAY_CEILING));
        vm.prank(owner);
        governance.grantRole(curatorRole, curator, tooLong);
    }

    function test_grantRole_refusesANewCuratorAboveTheCeiling() public {
        uint64 curatorRole = governance.CURATOR_ROLE();
        uint32 tooLong = CURATOR_DELAY_CEILING + 1;
        vm.expectRevert(abi.encodeWithSelector(CURATOR_DELAY_ABOVE_MAX, tooLong, CURATOR_DELAY_CEILING));
        vm.prank(owner);
        governance.grantRole(curatorRole, stranger, tooLong);
    }

    function test_grantRole_refusesRevokeThenGrantAboveTheCuratorCeiling() public {
        uint64 curatorRole = governance.CURATOR_ROLE();
        uint32 tooLong = CURATOR_DELAY_CEILING + 1;
        vm.startPrank(owner);
        governance.revokeRole(curatorRole, curator);
        vm.expectRevert(abi.encodeWithSelector(CURATOR_DELAY_ABOVE_MAX, tooLong, CURATOR_DELAY_CEILING));
        governance.grantRole(curatorRole, curator, tooLong);

        governance.grantRole(curatorRole, curator, CURATOR_DELAY_CEILING);
        vm.stopPrank();
        (, uint32 delay) = governance.hasRole(curatorRole, curator);
        assertEq(delay, CURATOR_DELAY_CEILING, "the ceiling itself passes");
    }

    /// @dev The cap is the Curator's alone: the Allocator's delay is not bounded by it.
    function test_grantRole_leavesOtherRolesUncapped() public {
        uint64 allocatorRole = governance.ALLOCATOR_ROLE();
        uint32 longer = CURATOR_DELAY_CEILING + 1;
        vm.prank(owner);
        governance.grantRole(allocatorRole, stranger, longer);
        (, uint32 delay) = governance.hasRole(allocatorRole, stranger);
        assertEq(delay, longer);
    }

    /// @dev D73: canon's execution window is `expiration()` overridden, asserted against the
    /// configured value rather than OZ's 1-week default, which is what proves the override is wired.
    function test_expiration_returnsTheConfiguredWindow() public view {
        assertEq(governance.expiration(), EXPIRATION, "expiration is the constructor immutable");
        assertTrue(governance.expiration() != uint32(1 weeks), "and not OpenZeppelin's default");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The role tree                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Owner is NOT `ADMIN_ROLE` any more; the Admin is a separate tier above it.
    function test_ownerRole_isNotTheAdminRole() public view {
        assertTrue(governance.OWNER_ROLE() != governance.ADMIN_ROLE(), "Owner and Admin are distinct roles");
    }

    /// @dev Five distinct ids, none of them `PUBLIC_ROLE` — a role that collided with the public
    /// one would make its gate open to everybody while still reading as a gate.
    function test_roleIds_areDistinctAndNotPublic() public view {
        uint64[5] memory ids = [
            governance.ADMIN_ROLE(),
            governance.OWNER_ROLE(),
            governance.CURATOR_ROLE(),
            governance.ALLOCATOR_ROLE(),
            governance.GUARDIAN_ROLE()
        ];
        for (uint256 i = 0; i < ids.length; i++) {
            assertTrue(ids[i] != governance.PUBLIC_ROLE(), "role is not PUBLIC_ROLE");
            for (uint256 j = i + 1; j < ids.length; j++) {
                assertTrue(ids[i] != ids[j], "role ids are distinct");
            }
        }
    }

    /// @dev The tree the constructor writes. The Guardian's edge is the one that matters: it is
    /// administered by the ADMIN, because revocation is instant and an Owner that administered
    /// the Guardian could strip the pause and the veto in one transaction.
    function test_constructor_wiresTheRoleTree() public view {
        assertEq(governance.getRoleAdmin(governance.OWNER_ROLE()), governance.ADMIN_ROLE(), "Admin appoints the Owner");
        assertEq(governance.getRoleAdmin(governance.CURATOR_ROLE()), governance.OWNER_ROLE(), "Owner appoints Curator");
        assertEq(
            governance.getRoleAdmin(governance.ALLOCATOR_ROLE()), governance.OWNER_ROLE(), "Owner appoints Allocator"
        );
        assertEq(
            governance.getRoleAdmin(governance.GUARDIAN_ROLE()),
            governance.ADMIN_ROLE(),
            "the ADMIN appoints the Guardian, not the Owner"
        );
    }

    /// @dev Each appointed holder is a member of exactly its role, with the one deliberate
    /// overlap below.
    function test_constructor_appointsEachHolder() public view {
        assertTrue(_isMember(governance.ADMIN_ROLE(), admin), "admin appointed");
        assertTrue(_isMember(governance.OWNER_ROLE(), owner), "owner appointed");
        assertTrue(_isMember(governance.CURATOR_ROLE(), curator), "curator appointed");
        assertTrue(_isMember(governance.ALLOCATOR_ROLE(), allocator), "allocator appointed");
        assertTrue(_isMember(governance.GUARDIAN_ROLE(), guardian), "guardian appointed");

        assertFalse(_isMember(governance.ADMIN_ROLE(), owner), "the Owner is not the Admin");
        assertFalse(_isMember(governance.OWNER_ROLE(), admin), "and the Admin is not the Owner");
    }

    /// @dev NO ROLE IS FORCED ON ANOTHER'S HOLDER: the Curator is NOT made an Allocator. Forcing it
    /// would hand every Curator all six Allocator doors whether or not anyone meant it to. The
    /// consequence at the gate -- a Curator-only principal refused at the five routine doors, and
    /// admitted at the defend door only by canon's own gate -- is asserted in `GovernanceGates.t.sol`.
    function test_constructor_doesNotMakeTheCuratorAnAllocator() public view {
        assertFalse(_isMember(governance.ALLOCATOR_ROLE(), curator), "the Curator does not hold ALLOCATOR_ROLE");
        assertTrue(_isMember(governance.ALLOCATOR_ROLE(), allocator), "the appointed Allocator does");
    }

    /// @dev AND NOTHING PREVENTS A DUAL APPOINTMENT. `AccessManager` lets one principal hold several
    /// roles, and the Owner administers both, so it may appoint the Curator as an Allocator too.
    /// It opens the five routine Allocator doors to that principal; canon's defend escalation does
    /// not depend on it, since `MetaVifi`'s defend gate admits every Curator.
    function test_owner_mayAppointTheCuratorAsAnAllocatorToo() public {
        uint64 allocatorRole = governance.ALLOCATOR_ROLE();
        vm.prank(owner);
        governance.grantRole(allocatorRole, curator, 0);

        assertTrue(_isMember(allocatorRole, curator), "the Owner made the Curator an Allocator as well");
        assertTrue(governance.isCurator(curator), "and it is still the Curator");
    }

    /// @dev `isCurator` is membership of `CURATOR_ROLE` and nothing wider: holding the Allocator
    /// role, or either tier above, does not make an address the Curator.
    function test_isCurator_reportsCuratorMembershipOnly() public view {
        assertTrue(governance.isCurator(curator), "the Curator");
        assertFalse(governance.isCurator(allocator), "not the Allocator");
        assertFalse(governance.isCurator(guardian), "not the Guardian");
        assertFalse(governance.isCurator(owner), "not the Owner, who appoints Curators");
        assertFalse(governance.isCurator(admin), "not the Admin");
        assertFalse(governance.isCurator(stranger), "not a stranger");
    }

    /// @dev Canon's veto (D72), wired literally: the Guardian is the role guardian over the two
    /// roles that can schedule. It is NOT the guardian of the two tiers above them.
    function test_guardian_vetoesTheCuratorAndAllocatorOnly() public view {
        assertEq(governance.getRoleGuardian(governance.CURATOR_ROLE()), governance.GUARDIAN_ROLE(), "curator veto");
        assertEq(governance.getRoleGuardian(governance.ALLOCATOR_ROLE()), governance.GUARDIAN_ROLE(), "allocator veto");
        assertEq(governance.getRoleGuardian(governance.OWNER_ROLE()), governance.ADMIN_ROLE(), "no veto over the Owner");
        assertEq(
            governance.getRoleGuardian(governance.GUARDIAN_ROLE()), governance.ADMIN_ROLE(), "nor over the Guardian"
        );
    }

    /// @dev Only the Curator is delayed, and it holds only the one grant that delay rides on.
    function test_constructor_delaysOnlyTheCurator() public {
        VifiGovernance.Delays memory d = _delays();
        d.curator = 2 days;
        VifiGovernance g = _deploy(_appointment(), d, EXPIRATION);

        (, uint32 asCurator) = g.hasRole(g.CURATOR_ROLE(), curator);
        assertEq(asCurator, 2 days, "the Curator's own delay");

        (, uint32 adminDelay) = g.hasRole(g.ADMIN_ROLE(), admin);
        (, uint32 ownerDelay) = g.hasRole(g.OWNER_ROLE(), owner);
        (, uint32 allocatorDelay) = g.hasRole(g.ALLOCATOR_ROLE(), allocator);
        (, uint32 guardianDelay) = g.hasRole(g.GUARDIAN_ROLE(), guardian);
        assertEq(adminDelay, 0, "the Admin acts instantly");
        assertEq(ownerDelay, 0, "the Owner acts instantly");
        assertEq(allocatorDelay, 0, "the Allocator acts instantly");
        assertEq(guardianDelay, 0, "the Guardian acts instantly");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*        Who appoints whom -- pinned in both directions       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Owner's whole power: appointing and revoking the Curator and the Allocator.
    function test_owner_grantsAndRevokesTheCuratorAndAllocator() public {
        address nextCurator = makeAddr("nextCurator");
        address nextAllocator = makeAddr("nextAllocator");
        uint64 curatorRole = governance.CURATOR_ROLE();
        uint64 allocatorRole = governance.ALLOCATOR_ROLE();

        vm.startPrank(owner);
        governance.grantRole(curatorRole, nextCurator, 0);
        governance.grantRole(allocatorRole, nextAllocator, 0);
        assertTrue(_isMember(curatorRole, nextCurator), "the Owner appointed a Curator");
        assertTrue(_isMember(allocatorRole, nextAllocator), "and an Allocator");

        governance.revokeRole(curatorRole, curator);
        governance.revokeRole(allocatorRole, allocator);
        vm.stopPrank();

        assertFalse(_isMember(curatorRole, curator), "and revoked the Curator");
        assertFalse(_isMember(allocatorRole, allocator), "and the Allocator");
    }

    /// @dev The Owner CANNOT touch the Guardian, in either direction. This is the edge that keeps
    /// a compromised Owner from stripping the pause and the veto.
    function test_owner_cannotGrantOrRevokeTheGuardian() public {
        uint64 guardianRole = governance.GUARDIAN_ROLE();
        uint64 adminRole = governance.ADMIN_ROLE();

        vm.startPrank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, owner, adminRole)
        );
        governance.grantRole(guardianRole, stranger, 0);

        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, owner, adminRole)
        );
        governance.revokeRole(guardianRole, guardian);
        vm.stopPrank();

        assertTrue(_isMember(guardianRole, guardian), "the Guardian survived the attempt");
    }

    /// @dev And the Admin can, which is the other half of the same edge.
    function test_admin_grantsAndRevokesTheGuardian() public {
        address nextGuardian = makeAddr("nextGuardian");
        uint64 guardianRole = governance.GUARDIAN_ROLE();

        vm.startPrank(admin);
        governance.grantRole(guardianRole, nextGuardian, 0);
        governance.revokeRole(guardianRole, guardian);
        vm.stopPrank();

        assertTrue(_isMember(guardianRole, nextGuardian), "the Admin appointed a Guardian");
        assertFalse(_isMember(guardianRole, guardian), "and revoked the old one");
    }

    /// @dev THE ADMIN CANNOT APPOINT A CURATOR DIRECTLY, which the "Admin holds structure" framing
    /// makes easy to assume the opposite of. `CURATOR_ROLE` is administered by the Owner, so the
    /// Admin is refused -- it would first have to grant itself `OWNER_ROLE`, a visible step that
    /// waits the grant delay. D81 in this topology: holding a tier is not holding the tiers below.
    function test_admin_cannotAppointACuratorDirectly() public {
        uint64 curatorRole = governance.CURATOR_ROLE();
        uint64 ownerRole = governance.OWNER_ROLE();

        vm.prank(admin);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, admin, ownerRole)
        );
        governance.grantRole(curatorRole, stranger, 0);
    }

    /// @dev A stranger is refused at the Curator's appointment, and the refusal names the role
    /// that COULD have granted it: the Owner, not the Admin.
    function test_grantRole_refusesAStrangerAndNamesTheOwner() public {
        uint64 curatorRole = governance.CURATOR_ROLE();
        uint64 ownerRole = governance.OWNER_ROLE();

        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, stranger, ownerRole)
        );
        governance.grantRole(curatorRole, stranger, 0);
    }

    /// @dev Rotation: the predicate follows the store in the same transaction, because nothing
    /// caches an appointment.
    function test_isCurator_followsRotation() public {
        address nextCurator = makeAddr("nextCurator");
        uint64 curatorRole = governance.CURATOR_ROLE();

        vm.startPrank(owner);
        governance.grantRole(curatorRole, nextCurator, 0);
        governance.revokeRole(curatorRole, curator);
        vm.stopPrank();

        assertTrue(governance.isCurator(nextCurator), "the new Curator is appointed");
        assertFalse(governance.isCurator(curator), "the old Curator is not");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The structural levers                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Owner holds none of the structural levers. Every one of them is `ADMIN_ROLE` by
    /// `AccessManager`'s default, and none is sealed or overridden here -- so the refusal is the
    /// rented `onlyAuthorized`, naming `ADMIN_ROLE` as the role that would have passed.
    function test_owner_cannotCallAnyStructuralLever() public {
        address target = makeAddr("target");
        uint64 adminRole = governance.ADMIN_ROLE();
        uint64 curatorRole = governance.CURATOR_ROLE();
        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = bytes4(0x12345678);
        bytes memory refusal =
            abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, owner, adminRole);

        vm.startPrank(owner);
        vm.expectRevert(refusal);
        governance.setRoleAdmin(curatorRole, adminRole);
        vm.expectRevert(refusal);
        governance.setRoleGuardian(curatorRole, adminRole);
        vm.expectRevert(refusal);
        governance.setTargetFunctionRole(target, selectors, curatorRole);
        vm.expectRevert(refusal);
        governance.setTargetClosed(target, true);
        vm.expectRevert(refusal);
        governance.setTargetAdminDelay(target, 1 days);
        vm.expectRevert(refusal);
        governance.updateAuthority(target, address(governance));
        vm.expectRevert(refusal);
        governance.setGrantDelay(curatorRole, 1 days);
        vm.expectRevert(refusal);
        governance.labelRole(curatorRole, "curator");
        vm.expectRevert(refusal);
        governance.bindMetaVifi(address(this));
        vm.expectRevert(refusal);
        governance.bindKeeper(address(this));
        vm.stopPrank();
    }

    /// @dev And the Admin holds all of them. `updateAuthority` is absent from this list on
    /// purpose: the Admin passes its authorisation, but the lever then calls `setAuthority` on
    /// the target, which no non-`AccessManaged` target has. Against `MetaVifi` that makes it
    /// inert -- D70's point -- and `GovernanceGates.t.sol` pins it there.
    function test_admin_callsTheStructuralLevers() public {
        address target = makeAddr("target");
        uint64 curatorRole = governance.CURATOR_ROLE();
        uint64 ownerRole = governance.OWNER_ROLE();
        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = bytes4(0x12345678);

        vm.startPrank(admin);
        governance.setRoleAdmin(curatorRole, ownerRole);
        governance.setRoleGuardian(curatorRole, governance.GUARDIAN_ROLE());
        governance.setTargetFunctionRole(target, selectors, curatorRole);
        governance.setTargetClosed(target, true);
        governance.setTargetAdminDelay(target, 0);
        governance.setGrantDelay(curatorRole, 0);
        governance.labelRole(curatorRole, "curator");
        governance.bindMetaVifi(address(this));
        governance.bindKeeper(address(this));
        vm.stopPrank();

        assertEq(governance.getTargetFunctionRole(target, selectors[0]), curatorRole, "the Admin remapped a selector");
        assertTrue(governance.isTargetClosed(target), "and closed a target");
    }

    /// @dev NOTHING IN THE ROLE TABLE IS WRITE-ONCE, pinned because the binder's name and its own
    /// refusal to re-run both suggest otherwise. After the binder has run, the Admin still remaps
    /// a mapped selector -- instantly, since the target admin delay is zero.
    function test_admin_remapsASelectorAfterTheBinderHasRun() public {
        vm.startPrank(admin);
        governance.bindMetaVifi(address(this));

        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = bytes4(keccak256("pause(bool,bytes32,uint256)"));
        assertEq(
            governance.getTargetFunctionRole(address(this), selectors[0]),
            governance.GUARDIAN_ROLE(),
            "the binder mapped the pause to the Guardian"
        );

        governance.setTargetFunctionRole(address(this), selectors, governance.CURATOR_ROLE());
        vm.stopPrank();

        assertEq(
            governance.getTargetFunctionRole(address(this), selectors[0]),
            governance.CURATOR_ROLE(),
            "and the Admin moved it anyway: the binder ran once, the mapping did not freeze"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Grant delays, and revocation                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The configured grant delay reaches all five roles, and it does NOT land at deployment:
    /// setting it goes through `Time.withUpdate`, which applies OpenZeppelin's `minSetback()` even
    /// to the first change off zero. Pinned in both directions -- inert on day zero, live after
    /// the setback -- so the five-day window is a documented property rather than a surprise.
    function test_grantDelay_landsFiveDaysAfterDeploymentForAllFiveRoles() public {
        VifiGovernance.Delays memory d = _delays();
        d.grant = 3 days;
        VifiGovernance g = _deploy(_appointment(), d, EXPIRATION);

        assertEq(g.minSetback(), OZ_MIN_SETBACK, "minSetback is OpenZeppelin's, not overridden");
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), 0, "inert on day zero");

        vm.warp(block.timestamp + OZ_MIN_SETBACK);
        uint64[5] memory roles =
            [g.ADMIN_ROLE(), g.OWNER_ROLE(), g.CURATOR_ROLE(), g.ALLOCATOR_ROLE(), g.GUARDIAN_ROLE()];
        for (uint256 i = 0; i < roles.length; i++) {
            assertEq(g.getRoleGrantDelay(roles[i]), 3 days, "the grant delay is live on every role");
        }
    }

    /// @dev AND IT ACTUALLY DELAYS AN APPOINTMENT IN EACH OF THE FIVE, granted by each role's own
    /// admin. Read through `hasRole`, which reports a pending member as NOT a member -- so a
    /// grant delay that was configured but never applied would fail here rather than in a getter.
    function test_grantDelay_delaysAnAppointmentInEachRole() public {
        VifiGovernance.Delays memory d = _delays();
        d.grant = 1 days;
        VifiGovernance g = _deploy(_appointment(), d, EXPIRATION);
        vm.warp(block.timestamp + OZ_MIN_SETBACK);

        address[5] memory next = [
            makeAddr("nextAdmin"),
            makeAddr("nextOwner"),
            makeAddr("nextCurator"),
            makeAddr("nextAllocator"),
            makeAddr("nextGuardian")
        ];
        uint64[5] memory roles =
            [g.ADMIN_ROLE(), g.OWNER_ROLE(), g.CURATOR_ROLE(), g.ALLOCATOR_ROLE(), g.GUARDIAN_ROLE()];

        vm.startPrank(admin); // the Admin appoints the Admin, the Owner and the Guardian
        g.grantRole(roles[0], next[0], 0);
        g.grantRole(roles[1], next[1], 0);
        g.grantRole(roles[4], next[4], 0);
        vm.stopPrank();
        vm.startPrank(owner); // the Owner appoints the Curator and the Allocator
        g.grantRole(roles[2], next[2], 0);
        g.grantRole(roles[3], next[3], 0);
        vm.stopPrank();

        for (uint256 i = 0; i < roles.length; i++) {
            (bool pending,) = g.hasRole(roles[i], next[i]);
            assertFalse(pending, "not a member while the grant delay runs");
        }

        vm.warp(block.timestamp + 1 days);
        for (uint256 i = 0; i < roles.length; i++) {
            (bool live,) = g.hasRole(roles[i], next[i]);
            assertTrue(live, "a member once it has elapsed");
        }
    }

    /// @dev REVOCATION IS IMMEDIATE, and it is pinned because it is the documented asymmetry the
    /// Guardian's placement rests on. A grant waits the grant delay; a revoke waits nothing --
    /// asserted here WITH a live grant delay, so the test cannot pass by both being instant.
    function test_revocation_isImmediateEvenUnderAGrantDelay() public {
        VifiGovernance.Delays memory d = _delays();
        d.grant = 3 days;
        VifiGovernance g = _deploy(_appointment(), d, EXPIRATION);
        vm.warp(block.timestamp + OZ_MIN_SETBACK);
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), 3 days, "a grant delay is live");

        uint64 curatorRole = g.CURATOR_ROLE();
        uint64 guardianRole = g.GUARDIAN_ROLE();

        vm.prank(owner);
        g.revokeRole(curatorRole, curator);
        (bool curatorStays,) = g.hasRole(curatorRole, curator);
        assertFalse(curatorStays, "the Owner removed the Curator in the same block");

        vm.prank(admin);
        g.revokeRole(guardianRole, guardian);
        (bool guardianStays,) = g.hasRole(guardianRole, guardian);
        assertFalse(guardianStays, "and the Admin removed the Guardian in the same block");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The committed config, actually parsed          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev THE DEPLOYED POLICY IS THE CONFIG FILE, NOT THIS SUITE'S LITERALS, so the file is
    /// read and constructed against rather than described. A renamed or mistyped key parses to
    /// ZERO, and building the real contract from the real file is what puts the compiled range
    /// and every zero-appointment refusal inside the assertion.
    function test_config_governanceSectionBuildsARealDeployment() public {
        string memory config = vm.readFile("config.toml");

        VifiGovernance g = new VifiGovernance(
            Deploy.resolveGovernance(config, Addresses.BASE_SEPOLIA),
            Deploy.resolveDelays(config, Addresses.BASE_SEPOLIA),
            Deploy.resolveExecutionWindow(config)
        );

        assertEq(g.expiration(), Deploy.resolveExecutionWindow(config), "the file's window is the deployed one");
    }

    /// @dev `grant` should be at least `curator`, or the Curator's configured delay is only a
    /// starting value: the Owner can revoke and re-grant the Curator with any delay, waiting only
    /// the grant delay. Not enforced on-chain; checked against the committed file here so a
    /// config edit that inverts them fails in CI rather than going unnoticed.
    function test_config_theGrantDelayCoversTheCuratorDelay() public view {
        VifiGovernance.Delays memory d = Deploy.resolveDelays(vm.readFile("config.toml"), Addresses.BASE_SEPOLIA);
        assertGe(d.grant, d.curator, "grant >= curator, or the Curator timelock is only a starting value");
    }

    /// @dev The mainnet delays in the committed file build a real `VifiGovernance`, so the compiled
    /// Curator ceiling accepts them, and the Curator role carries the one-day delay from genesis. The
    /// holders are test addresses because the mainnet Safes are not created yet (the file keeps zeros).
    function test_config_baseMainnetDelaysBuildARealGovernance() public {
        string memory config = vm.readFile("config.toml");
        VifiGovernance.Delays memory d = Deploy.resolveDelays(config, Addresses.BASE);

        VifiGovernance g = _deploy(_appointment(), d, Deploy.resolveExecutionWindow(config));

        (, uint32 executionDelay,,) = g.getAccess(g.CURATOR_ROLE(), curator);
        assertEq(executionDelay, 1 days, "the Curator holds a one-day execution delay from genesis");
        assertGe(d.grant, d.curator, "grant >= curator, or the Curator timelock is only a starting value");

        // Grant delays apply five days after deployment, so each reads zero until then.
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), 0, "grant delay reads zero at first");
        vm.warp(block.timestamp + OZ_MIN_SETBACK);
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), d.grant, "and the configured value after five days");
    }

    /// @dev The remaining governance numbers, each bounded against the contract that carries its
    /// compiled range. The bounds are written out rather than read off the contracts: they are
    /// `internal`, and a test that asked the contract under test for its bound would agree with it
    /// however wrong it was.
    function test_config_theRemainingWindowsSitInsideTheirCompiledRanges() public view {
        string memory config = vm.readFile("config.toml");

        uint256 pauseMax = Deploy.resolvePauseMax(config);
        assertGt(pauseMax, 0, "a zero pause_max is a protocol with no emergency stop");
        assertLe(pauseMax, 7 days, "canon's G-49 ceiling");

        // A FLOOR, not a ceiling -- a shorter window resets the accumulator more often and so
        // LOOSENS the Allocator's cap. See `MetaVifi.DefendWindowTooShort`.
        assertGe(Deploy.resolveDefendWindow(config), 1 days, "canon's defend window, and the floor under it");

        // A RATIO, not a window, which is why it reads from `[governance.caps]`. Bounded above
        // by canon's G-48 25% and refused at zero, where the Allocator's defend would be frozen.
        uint256 defendCapBps = Deploy.resolveDefendCapBps(config);
        assertGt(defendCapBps, 0, "a zero cap freezes the Allocator's defend entirely");
        assertLe(defendCapBps, 2_500, "canon's 25%, ratified by G-48");

        uint256 maxGamma = Deploy.resolveMaxGamma(config);
        assertGt(maxGamma, 0, "a zero ceiling admits no fee-bearing currency at all");
        assertLe(maxGamma, 5e16, "canon's G-48 5%");
    }

    /// @dev Membership without the execution delay `hasRole` also returns.
    function _isMember(uint64 roleId, address account) internal view returns (bool isMember) {
        (isMember,) = governance.hasRole(roleId, account);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The deploy role sweep                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The limitation and its fix in one test: a deploy seats the signing key in all
    /// five roles so the Admin-gated binders work, then hands the whole table over. The
    /// assertion that matters is the second half -- the deploy key holds NOTHING afterwards,
    /// including Admin. A sweep that granted correctly and forgot to stand down would leave a
    /// single EOA with Admin over the protocol and would pass a grants-only test.
    function test_sweepRoles_movesEveryRoleOffTheDeployKey() public {
        address deployer = makeAddr("deployer");
        VifiGovernance gov = _deploy(Deploy.soloAppointment(deployer), _delays(), EXPIRATION);

        vm.startPrank(deployer);
        Deploy.sweepRoles(gov, _appointment(), _delays(), deployer);
        vm.stopPrank();

        _assertSeated(gov, gov.ADMIN_ROLE(), admin, deployer);
        _assertSeated(gov, gov.OWNER_ROLE(), owner, deployer);
        _assertSeated(gov, gov.CURATOR_ROLE(), curator, deployer);
        _assertSeated(gov, gov.ALLOCATOR_ROLE(), allocator, deployer);
        _assertSeated(gov, gov.GUARDIAN_ROLE(), guardian, deployer);
    }

    /// @dev The Curator's execution delay is a property of the member, not of the role, so a
    /// re-grant that dropped it would hand the configured Curator an instant door and no test
    /// keyed on membership alone would notice.
    /// @dev Through the deploy path: the deploy key binds the vault and applies the configured
    /// fees as the Owner it still is, and after the sweep only the configured Owner reaches the fee
    /// door. A small core stub reports the depth cap used by the fee guard.
    function test_sweepRoles_leavesTheVaultFeeDoorWithTheConfiguredOwner() public {
        address deployer = makeAddr("deployer");
        VifiGovernance gov = _deploy(Deploy.soloAppointment(deployer), _delays(), EXPIRATION);
        VifiUSDC vault = new VifiUSDC(address(new DepthFeeCoreStub()), makeAddr("usdc"), address(gov), 7 days, 14 days);

        vm.startPrank(deployer);
        Deploy.bindVaultGovernance(gov, vault);
        Deploy.applyVaultFees(vault, 25, 25, 0, 0);
        Deploy.sweepRoles(gov, _appointment(), _delays(), deployer);
        vm.stopPrank();

        vm.prank(deployer);
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.NotGovernance.selector, deployer, VifiUSDC.setFees.selector));
        vault.setFees(50, 25, 0, 0);

        vm.prank(owner);
        vault.setFees(50, 25, 0, 0);
        (uint16 entry,,,) = vault.fees();
        assertEq(entry, 50, "the configured Owner changed the fee within its floor");
    }

    /// @dev The deployability gate for governance (AGENTS section 11), which this change alters by
    /// adding `bindVault`.
    function test_bytecodeSize_belowEip170() public {
        VifiGovernance gov = _deploy(_appointment(), _delays(), EXPIRATION);
        uint256 size = address(gov).code.length;
        assertLt(size, 24_576, "VifiGovernance runtime exceeds the size budget");
        vm.snapshotValue("VifiGovernance bytecode size", size);
    }

    /// @dev The committed `[vault_fees]` row parses and clears the compiled caps, so the deploy's
    /// `applyVaultFees` cannot revert on it mid-broadcast.
    function test_configuredVaultFees_applyWithinTheCaps() public {
        (uint16 entry, uint16 exit_, uint16 mgmt, uint16 perf) = Deploy.vaultFees(vm.readFile("config.toml"));
        address deployer = makeAddr("deployer");
        VifiGovernance gov = _deploy(Deploy.soloAppointment(deployer), _delays(), EXPIRATION);
        VifiUSDC vault = new VifiUSDC(address(new DepthFeeCoreStub()), makeAddr("usdc"), address(gov), 7 days, 14 days);

        vm.startPrank(deployer);
        Deploy.bindVaultGovernance(gov, vault);
        Deploy.applyVaultFees(vault, entry, exit_, mgmt, perf);
        vm.stopPrank();

        (uint16 e, uint16 x, uint16 m, uint16 p) = vault.fees();
        assertEq(e, entry, "entry fee");
        assertEq(x, exit_, "exit fee");
        assertEq(m, mgmt, "management fee");
        assertEq(p, perf, "performance fee");
    }

    function test_sweepRoles_carriesTheCuratorExecutionDelay() public {
        address deployer = makeAddr("deployer");
        VifiGovernance.Delays memory d = VifiGovernance.Delays({curator: 2 days, grant: 0});
        VifiGovernance gov = _deploy(Deploy.soloAppointment(deployer), d, EXPIRATION);

        vm.startPrank(deployer);
        Deploy.sweepRoles(gov, _appointment(), d, deployer);
        vm.stopPrank();

        (bool isMember, uint32 executionDelay) = gov.hasRole(gov.CURATOR_ROLE(), curator);
        assertTrue(isMember, "curator seated");
        assertEq(executionDelay, 2 days, "curator execution delay carried");
    }

    /// @dev The single-signer testnet posture, where `[governance]` names the deploy key in every
    /// seat. Each revocation is skipped rather than emptying the seat it just filled.
    function test_sweepRoles_keepsTheDeployKeySeatedWhenItIsTheConfiguredHolder() public {
        address deployer = makeAddr("deployer");
        VifiGovernance gov = _deploy(Deploy.soloAppointment(deployer), _delays(), EXPIRATION);

        vm.startPrank(deployer);
        Deploy.sweepRoles(gov, Deploy.soloAppointment(deployer), _delays(), deployer);
        vm.stopPrank();

        (bool isAdmin,) = gov.hasRole(gov.ADMIN_ROLE(), deployer);
        (bool isOwner,) = gov.hasRole(gov.OWNER_ROLE(), deployer);
        (bool isCurator,) = gov.hasRole(gov.CURATOR_ROLE(), deployer);
        assertTrue(isAdmin && isOwner && isCurator, "deploy key keeps every seat it configures");
    }

    function _assertSeated(VifiGovernance gov, uint64 role, address holder, address deployer) internal view {
        (bool holderSeated,) = gov.hasRole(role, holder);
        (bool deployerSeated,) = gov.hasRole(role, deployer);
        assertTrue(holderSeated, "configured holder seated");
        assertFalse(deployerSeated, "deploy key stood down");
    }
}
