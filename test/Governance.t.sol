// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice `VifiGovernance` on its own: the constructor's compiled ranges, the role veneer, and
/// the two overrides that turn canon's execution window and setback floor into config (D73, D77).
/// The gates those roles open live in `test/GovernanceGates.t.sol`, which needs a fork and a
/// whole protocol; nothing here does.
contract VifiGovernanceTest is Test {
    address internal owner = makeAddr("owner");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");
    address internal stranger = makeAddr("stranger");

    uint32 internal constant EXPIRATION = 1 days; // canon's execution window (#149)
    uint32 internal constant MIN_SETBACK = 5 days; // OZ's own default, inside our range

    VifiGovernance internal governance;

    function setUp() public {
        governance = _deploy(_appointment(), _delays(), EXPIRATION, MIN_SETBACK);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Fixtures                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _appointment() internal view returns (VifiGovernance.Appointment memory a) {
        a.owner = owner;
        a.curator = curator;
        a.allocator = allocator;
        a.guardian = guardian;
    }

    /// @dev Every delay zero, which is what a testnet `[governance.delays]` says and what the
    /// spec's closing section calls the enforcement surface without the threat model. The
    /// delay lifecycle is driven from a non-zero curator delay in its own tests below.
    function _delays() internal pure returns (VifiGovernance.Delays memory) {
        return VifiGovernance.Delays({curator: 0, allocator: 0, guardian: 0, owner: 0, grant: 0});
    }

    function _deploy(
        VifiGovernance.Appointment memory a,
        VifiGovernance.Delays memory d,
        uint32 expiration_,
        uint32 minSetback_
    ) internal returns (VifiGovernance) {
        return new VifiGovernance(a, d, expiration_, minSetback_);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The compiled ranges                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Zero is what a missing or misspelled `admission_execution` key parses to, and it is
    /// the one value that must never reach `expiration()`: a scheduled operation would expire in
    /// the same block it became valid, so the Curator could never execute anything it scheduled.
    function test_constructor_refusesZeroExpiration() public {
        vm.expectRevert(abi.encodeWithSelector(VifiGovernance.ExpirationOutOfRange.selector, uint32(0)));
        _deploy(_appointment(), _delays(), 0, MIN_SETBACK);
    }

    /// @dev Config may tighten the compiled ceiling, never loosen it (D77) — canon's
    /// "over-cap configurations are unrepresentable" applied to the execution window.
    function test_constructor_refusesExpirationPastTheCompiledCeiling() public {
        uint32 tooLong = uint32(7 days) + 1;
        vm.expectRevert(abi.encodeWithSelector(VifiGovernance.ExpirationOutOfRange.selector, tooLong));
        _deploy(_appointment(), _delays(), tooLong, MIN_SETBACK);
    }

    /// @dev The ceiling itself is admitted — the range is inclusive at the top, so an operator
    /// who wants OZ's own default week gets it rather than being pushed one second under.
    function test_constructor_admitsExpirationAtTheCompiledCeiling() public {
        VifiGovernance g = _deploy(_appointment(), _delays(), uint32(7 days), MIN_SETBACK);
        assertEq(g.expiration(), uint32(7 days), "expiration at the ceiling");
    }

    /// @dev The Owner arm of the zero-appointment guard lives in the RENTED constructor, not
    /// ours, and it is asserted here rather than duplicated there: `AccessManager` runs first
    /// and refuses a zero initial admin by its own name. A `ZeroAppointment` clause for the
    /// Owner could never fire, so there is none.
    function test_constructor_refusesAZeroOwnerThroughTheRentedGuard() public {
        VifiGovernance.Appointment memory a = _appointment();
        a.owner = address(0);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerInvalidInitialAdmin.selector, address(0)));
        _deploy(a, _delays(), EXPIRATION, MIN_SETBACK);
    }

    /// @dev `minSetback` is the ONLY bound on an Owner-level compromise shortening the Curator's
    /// execution delay, so zero makes that bound vacuous.
    function test_constructor_refusesMinSetbackBelowTheCompiledFloor() public {
        uint32 tooShort = uint32(1 days) - 1;
        vm.expectRevert(abi.encodeWithSelector(VifiGovernance.MinSetbackOutOfRange.selector, tooShort));
        _deploy(_appointment(), _delays(), EXPIRATION, tooShort);
    }

    /// @dev And a ceiling, because `Time.withUpdate` applies the setback to delay INCREASES too
    /// (`Time.sol:109`, `max(minSetback, ...)`), so an enormous value delays the defensive
    /// retune exactly as long as the dangerous one.
    function test_constructor_refusesMinSetbackPastTheCompiledCeiling() public {
        uint32 tooLong = uint32(7 days) + 1;
        vm.expectRevert(abi.encodeWithSelector(VifiGovernance.MinSetbackOutOfRange.selector, tooLong));
        _deploy(_appointment(), _delays(), EXPIRATION, tooLong);
    }

    /// @dev Each of the three appointed roles is a free operator input that nothing downstream
    /// refuses: a zero Guardian is a protocol with no pause and no veto, and it deploys happily.
    function test_constructor_refusesAnyZeroAppointment() public {
        VifiGovernance.Appointment memory a = _appointment();
        a.curator = address(0);
        vm.expectRevert(VifiGovernance.ZeroAppointment.selector);
        _deploy(a, _delays(), EXPIRATION, MIN_SETBACK);

        a = _appointment();
        a.allocator = address(0);
        vm.expectRevert(VifiGovernance.ZeroAppointment.selector);
        _deploy(a, _delays(), EXPIRATION, MIN_SETBACK);

        a = _appointment();
        a.guardian = address(0);
        vm.expectRevert(VifiGovernance.ZeroAppointment.selector);
        _deploy(a, _delays(), EXPIRATION, MIN_SETBACK);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The two overrides                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev D73: canon's `validAt..validAt+1d` execution window is `expiration()` overridden,
    /// not a pending-row store. Asserted against the configured value rather than OZ's 1-week
    /// default, which is what proves the override is wired.
    function test_expiration_returnsTheConfiguredWindow() public view {
        assertEq(governance.expiration(), EXPIRATION, "expiration is the constructor immutable");
        assertTrue(governance.expiration() != uint32(1 weeks), "and not OpenZeppelin's default");
    }

    function test_minSetback_returnsTheConfiguredSetback() public view {
        assertEq(governance.minSetback(), MIN_SETBACK, "minSetback is the constructor immutable");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The role veneer                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's Owner IS AccessManager's admin rather than a fifth role beside it, which is
    /// what makes `onlyAuthorized` on the appointment surface mean "the Owner".
    function test_ownerRole_isTheAccessManagerAdminRole() public view {
        assertEq(governance.OWNER_ROLE(), governance.ADMIN_ROLE(), "Owner is ADMIN_ROLE");
    }

    /// @dev Four distinct ids, none of them `PUBLIC_ROLE` — a role that collided with the public
    /// one would make its gate open to everybody while still reading as a gate.
    function test_roleIds_areDistinctAndNotPublic() public view {
        uint64[4] memory ids = [
            governance.OWNER_ROLE(), governance.CURATOR_ROLE(), governance.ALLOCATOR_ROLE(), governance.GUARDIAN_ROLE()
        ];
        for (uint256 i = 0; i < ids.length; i++) {
            assertTrue(ids[i] != governance.PUBLIC_ROLE(), "role is not PUBLIC_ROLE");
            for (uint256 j = i + 1; j < ids.length; j++) {
                assertTrue(ids[i] != ids[j], "role ids are distinct");
            }
        }
    }

    /// @dev The named veneer, which is the whole reason consumers never write a role id.
    function test_namedViews_reportTheAppointedHolders() public view {
        assertTrue(governance.isOwner(owner), "owner appointed");
        assertTrue(governance.isCurator(curator), "curator appointed");
        assertTrue(governance.isAllocator(allocator), "allocator appointed");
        assertTrue(governance.isGuardian(guardian), "guardian appointed");
    }

    /// @dev And they are exclusive, with exactly one deliberate exception below: an appointment
    /// to one role is not an appointment to another, which is what stops the defend-cap
    /// exemption reading true for the Allocator.
    function test_namedViews_doNotLeakAcrossRoles() public view {
        assertFalse(governance.isCurator(allocator), "the Allocator is not the Curator");
        assertFalse(governance.isCurator(guardian), "the Guardian is not the Curator");
        assertFalse(governance.isGuardian(curator), "the Curator is not the Guardian");
        assertFalse(governance.isOwner(curator), "the Curator is not the Owner");
        assertFalse(governance.isCurator(stranger), "a stranger holds nothing");
        assertFalse(governance.isAllocator(stranger), "nor any other");
    }

    /// @dev The one deliberate overlap, and it is `deployHubToHeadroom`'s gate rather than an
    /// accident: `AccessManager` maps a selector to exactly one role id, so canon's
    /// "Allocator within cap, Curator above it" is expressed by giving the Curator the
    /// Allocator's role and letting the core skip its own cap for a caller `isCurator` admits.
    /// Asserted here so that removing the grant breaks a test that says why it exists.
    function test_curator_alsoHoldsTheAllocatorRole() public view {
        assertTrue(governance.isAllocator(curator), "the Curator holds ALLOCATOR_ROLE");
        assertTrue(governance.isCurator(curator), "and remains the Curator");
    }

    /// @dev Canon's veto (D72), wired literally: the Guardian is AccessManager's role guardian
    /// over the two roles that can schedule, which is what gives it `cancel()` over their queue.
    function test_guardian_isTheRoleGuardianForCuratorAndAllocator() public view {
        assertEq(governance.getRoleGuardian(governance.CURATOR_ROLE()), governance.GUARDIAN_ROLE(), "curator veto");
        assertEq(governance.getRoleGuardian(governance.ALLOCATOR_ROLE()), governance.GUARDIAN_ROLE(), "allocator veto");
    }

    /// @dev The Guardian must act instantly, so it is deliberately NOT given a role guardian of
    /// its own — a Guardian whose own grants could be vetoed by a compromised peer is not an
    /// emergency stop. It keeps AccessManager's default, `ADMIN_ROLE`.
    function test_guardianRole_keepsTheAdminAsItsOwnGuardian() public view {
        assertEq(governance.getRoleGuardian(governance.GUARDIAN_ROLE()), governance.ADMIN_ROLE(), "guardian's guardian");
    }

    /// @dev The configured execution delays reach the grant, which is the whole of D72: the
    /// Curator's admission timelock and the Guardian's veto window are this one number.
    function test_constructor_wiresTheConfiguredExecutionDelays() public {
        VifiGovernance.Delays memory d = _delays();
        d.curator = 2 days;
        d.allocator = 1 hours;
        VifiGovernance g = _deploy(_appointment(), d, EXPIRATION, MIN_SETBACK);

        (bool isCurator, uint32 curatorDelay) = g.hasRole(g.CURATOR_ROLE(), curator);
        assertTrue(isCurator, "curator is a member");
        assertEq(curatorDelay, 2 days, "curator execution delay");

        (, uint32 allocatorDelay) = g.hasRole(g.ALLOCATOR_ROLE(), allocator);
        assertEq(allocatorDelay, 1 hours, "allocator execution delay");

        (, uint32 guardianDelay) = g.hasRole(g.GUARDIAN_ROLE(), guardian);
        assertEq(guardianDelay, 0, "the Guardian acts instantly");
    }

    /// @dev The grant delay is per-role state on AccessManager and applies before a NEW holder's
    /// appointment takes effect. It is one config key across the three appointed roles.
    /// @dev IT IS PENDING AT DEPLOYMENT AND LANDS `minSetback` LATER, which is the rented
    /// machinery and not a choice made here: `Time.withUpdate` schedules every delay change,
    /// including the first one off zero, to take effect `minSetback()` in the future
    /// (`Time.sol:109`). Pinned in both directions so that the window is a documented property
    /// rather than a surprise read off a live deployment.
    function test_constructor_wiresTheConfiguredGrantDelay() public {
        VifiGovernance.Delays memory d = _delays();
        d.grant = 3 days;
        VifiGovernance g = _deploy(_appointment(), d, EXPIRATION, MIN_SETBACK);

        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), 0, "inert until the setback elapses");

        vm.warp(block.timestamp + MIN_SETBACK);
        assertEq(g.getRoleGrantDelay(g.CURATOR_ROLE()), 3 days, "curator grant delay");
        assertEq(g.getRoleGrantDelay(g.ALLOCATOR_ROLE()), 3 days, "allocator grant delay");
        assertEq(g.getRoleGrantDelay(g.GUARDIAN_ROLE()), 3 days, "guardian grant delay");
    }

    /// @dev The appointment surface is the Owner's alone. A stranger calling the rented
    /// machinery directly is refused by AccessManager's own `onlyAuthorized`, which is the
    /// point of renting it rather than re-deriving the check.
    function test_grantRole_refusesAnyoneButTheOwner() public {
        uint64 curatorRole = governance.CURATOR_ROLE();
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, stranger, 0));
        governance.grantRole(curatorRole, stranger, 0);
    }

    /// @dev Rotation: the Owner grants the Curator role to a new address and revokes the old
    /// one, and the veneer follows in the same transaction. Nothing caches an appointment.
    function test_namedViews_followRotation() public {
        address newCurator = makeAddr("newCurator");

        vm.startPrank(owner);
        governance.grantRole(governance.CURATOR_ROLE(), newCurator, 0);
        governance.revokeRole(governance.CURATOR_ROLE(), curator);
        vm.stopPrank();

        assertTrue(governance.isCurator(newCurator), "the new Curator is appointed");
        assertFalse(governance.isCurator(curator), "the old Curator is not");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             The committed config, actually parsed          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev THE DEPLOYED POLICY IS THE CONFIG FILE, NOT THIS SUITE'S LITERALS, so the file is
    /// read and constructed against rather than described. This is `SusdsAdapter.t.sol`'s
    /// `test_config_carriesAPremiumBound...` shape applied to `[governance]`: every key is a free
    /// operator input, a renamed or mistyped one parses to ZERO, and zero is a legal-looking
    /// value for most of them.
    /// @dev IT CONSTRUCTS RATHER THAN COMPARING. A test that asserted
    /// `resolveExecutionWindow(config) == 86400` would pass on a file whose value was outside
    /// every compiled range, because the ranges live in a constructor this suite would never
    /// have run. Building the real contract from the real file is what makes the compiled bounds
    /// part of the assertion.
    function test_config_governanceSectionBuildsARealDeployment() public {
        string memory config = vm.readFile("config.toml");

        VifiGovernance g = new VifiGovernance(
            Deploy.resolveGovernance(config),
            Deploy.resolveDelays(config),
            Deploy.resolveExecutionWindow(config),
            Deploy.resolveMinSetback(config)
        );

        assertEq(g.expiration(), Deploy.resolveExecutionWindow(config), "the file's window is the deployed one");
        assertEq(g.minSetback(), Deploy.resolveMinSetback(config), "and so is its setback");
    }

    /// @dev `[governance].owner` MUST equal `[owner].address`, and nothing but this holds them
    /// together at rest. `DeployVifi` refuses a mismatch before broadcasting, but by then the
    /// operator has already edited two sections of one file and believes they agree; catching it
    /// in CI is the cheaper place. The hazard is specific: `new MetaVifi` burns the governance
    /// address into an immutable with no `setAuthority` (D70), so the first binder reverting is
    /// already too late.
    function test_config_theSignerIsTheGovernanceOwner() public view {
        string memory config = vm.readFile("config.toml");
        assertEq(
            Deploy.resolveGovernance(config).owner,
            Deploy.resolveOwner(config),
            "[governance].owner and [owner].address are the same key twice"
        );
    }

    /// @dev The three remaining governance numbers, each asserted to build the contract that
    /// carries its compiled range. `pause_max` and `defend_window` reach `MetaVifi` and
    /// `max_gamma` reaches `ViFiFactory`, so they cannot be checked by constructing
    /// `VifiGovernance`; the bounds are restated here against the same file instead.
    /// @dev THE BOUNDS ARE WRITTEN OUT RATHER THAN READ OFF THE CONTRACTS, deliberately. Both
    /// constants are `internal`, and a test that asked the contract under test for the bound it
    /// is being held to would agree with it however wrong it was.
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

        uint256 maxAge = Deploy.resolveOracleMaxAge(config);
        assertGe(maxAge, 24 hours, "tighter than the feed's own cadence would refuse a healthy print");
        assertLe(maxAge, 14 days, "and a fortnight-old print of a managed float is not a price");
    }

    /// @dev The weekend, which is the whole reason `max_age` has the value it has (D79). NGN is
    /// not a G12 currency and the forex market closes for about 49 hours, so a bound at or under
    /// that span is breached every Sunday by a feed behaving exactly as designed -- and every
    /// mint and every exit reads `O_R`. Asserted against the closure rather than against 72h so
    /// that the test states the requirement and not the answer.
    function test_config_theOracleBoundClearsTheWeekendClosure() public view {
        uint256 maxAge = Deploy.resolveOracleMaxAge(vm.readFile("config.toml"));
        assertGt(maxAge, 49 hours, "a weekend-closed feed must not read as stale");
    }
}
