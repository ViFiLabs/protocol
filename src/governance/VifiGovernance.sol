// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AccessManager} from "@openzeppelin/contracts/access/manager/AccessManager.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {MetaVifi} from "src/core/MetaVifi.sol";
import {ViFiFactory} from "src/core/ViFiFactory.sol";
import {VifiKeeper} from "src/core/VifiKeeper.sol";

/// @notice The protocol's access model, rented. This contract IS OpenZeppelin's `AccessManager`
/// (D69) plus the smallest veneer that lets the protocol read its roles by name: five `uint64`
/// role ids, one membership predicate, one overridden getter and three binders.
/// @dev THE POINT IS HOW LITTLE IS HERE. Canon describes an admission timelock, a Guardian veto,
/// a 1-day execution window and a cancellation path. Every one of those is `AccessManager` state
/// already: the timelock is a role's execution delay, the veto is `cancel()` reached through
/// `setRoleGuardian`, the window is `expiration()`, and the queue is `schedule`/`execute`.
/// @dev IT IS A SEPARATE DEPLOYMENT AND NOT A MODULE INSIDE `MetaVifi` (D68) -- a rent-over-build
/// choice for audited machinery and one role store a future vault can share, not a move forced
/// by the byte wall.
/// @dev `MetaVifi` DOES NOT INHERIT `AccessManaged` AND MUST NOT (D70). `AccessManaged` carries
/// `setAuthority`, which lets an admin repoint a contract's whole governance layer. The consumers
/// here hold an immutable pointer at this contract and ask `canCall` instead -- which also makes
/// `updateAuthority` inert against them: the Admin holds that lever, and it reverts, because
/// `MetaVifi` and `ViFiFactory` have no `setAuthority` for it to call.
/// @dev THE SCHEDULED PATH NEEDS NO HANDSHAKE ON THE CONSUMER SIDE. `AccessManager.canCall`
/// returns `immediate = true` when the caller is the manager itself mid-`execute`, so a
/// consumer's plain `require(immediate)` honours both the instant path and a scheduled delay.
///
/// # THE TOPOLOGY
///
/// Five roles, two tiers of appointment:
///
///   ADMIN_ROLE (0) ─┬─ administers ─▶ OWNER_ROLE ─┬─ administers ─▶ CURATOR_ROLE
///                   │                             └─ administers ─▶ ALLOCATOR_ROLE
///                   └─ administers ─▶ GUARDIAN_ROLE
///
/// The ADMIN holds STRUCTURE: every lever `AccessManager` restricts to `ADMIN_ROLE` by default
/// (`setRoleAdmin`, `setRoleGuardian`, `setTargetFunctionRole`, `setTargetClosed`,
/// `setTargetAdminDelay`, `updateAuthority`, `setGrantDelay`, `labelRole`), both binders, and the
/// three one-shot pointer doors on `MetaVifi`. None of those levers is sealed or overridden here.
///
/// The OWNER holds APPOINTMENT and nothing else: it grants and revokes the Curator and the
/// Allocator. It has no door on `MetaVifi` at all.
///
/// THE GUARDIAN IS ADMINISTERED BY THE ADMIN, NOT THE OWNER, and that is the load-bearing edge in
/// the diagram. Revocation in `AccessManager` is instant. If the Owner administered the Guardian, a
/// compromised Owner could remove the pause and the veto in the same transaction as whatever it
/// meant to do next -- the stop would be revocable by the party it exists to stop.
///
/// D81, RESTATED FOR THIS TOPOLOGY. Holding `ADMIN_ROLE` or `OWNER_ROLE` is the power to appoint,
/// not to act: `AccessManager.hasRole` is plain membership with no admin fallthrough. Neither the
/// Admin nor the Owner passes a Curator- or Allocator-gated door without first being granted that
/// role, and that grant waits the grant delay. The Admin cannot even appoint a Curator directly:
/// `CURATOR_ROLE` is administered by the Owner, so the Admin would first have to grant itself
/// `OWNER_ROLE`.
///
/// # CAVEATS, DOCUMENTED RATHER THAN ENFORCED
///
/// None of the following has enforcing code. Each would need purpose-built machinery, and the
/// rule for this layer is that such a gap is documented rather than built.
///
/// NO CONTRACT REQUIREMENT ON THE OWNER OR THE ADMIN. Both are expected to be timelock or multisig
/// contracts, and nothing checks. Both roles carry zero execution delay, so an EOA holder acts
/// instantly -- and nobody can cancel it, because `cancel` resolves the manager's own functions to
/// `ADMIN_ROLE`'s guardian, which the Guardian is not. The Guardian's veto covers the Curator and
/// the Allocator and does not reach either tier above them.
///
/// THE EFFECTIVE CURATOR TIMELOCK IS AT MOST THE GRANT DELAY. The Owner may revoke the Curator and
/// re-grant the same address as a NEW member with any execution delay it likes, waiting only the
/// grant delay -- `AccessManager._grantRole`'s own comment says as much. So `grant` must be at
/// least `curator` for the configured Curator delay to mean more than a starting value.
///
/// GRANT DELAYS LAND FIVE DAYS AFTER DEPLOYMENT. `_setGrantDelay` goes through `Time.withUpdate`,
/// which applies `minSetback()` -- OpenZeppelin's `5 days`, not overridden here -- to every change,
/// including the constructor's own first one off zero. Every grant delay therefore reads zero for
/// the first five days whatever the config says.
///
/// NOTHING IN THE ROLE TABLE IS WRITE-ONCE. The binders refuse a second run, but that freezes only
/// the binder. The Admin can remap any selector, close any target, or unwire the Guardian's veto
/// with `setTargetFunctionRole`, `setTargetClosed` and `setRoleGuardian` -- instantly, because
/// every target admin delay is zero.
///
/// NO ROLE IS FORCED ON ANOTHER'S HOLDER. `AccessManager` lets one principal hold several roles,
/// and nothing here prevents the Owner appointing a Curator as an Allocator -- but nothing here
/// does it either. See the constructor for what such a dual appointment does and does not change.
contract VifiGovernance is AccessManager, IVifiGovernance {
    /// @notice The five role holders a deployment appoints.
    /// @dev THERE IS NO KEEPER PRINCIPAL AND THAT IS DELIBERATE. Canon's Keeper is the ABSENCE of a
    /// gate -- `markYield`, `realizeForLoss` and `convertExcessHeadroom` are permissionless
    /// because they are "mechanical, a cap not a judgment" (`core-maths.md:419`). The first two
    /// stay permissionless on `VifiKeeper`. `KEEPER_ROLE`
    /// below is not that: it is held by the `VifiKeeper` CONTRACT, the lock opener (D112), and no
    /// deployment appoints a person to it.
    struct Appointment {
        address admin; // ADMIN_ROLE: structure -- the levers, the binders, the pointer doors
        address owner; // OWNER_ROLE: appoints and revokes the Curator and the Allocator, nothing else
        address curator; // parameters, admissions and the termination door
        address allocator; // the deploy/withdraw surface, inside its own state-relative cap
        address guardian; // the pause and the veto; administered by the Admin, not the Owner
    }

    /// @notice The Curator's execution delay and the grant delay every role shares, seconds.
    /// @dev ONLY THE CURATOR IS DELAYED. The Admin, Owner, Allocator and Guardian all act with
    /// zero execution delay: the Guardian because a stop that had to be scheduled would arrive
    /// after the emergency, the Allocator because canon's defend responds to a market move, and
    /// the Admin and Owner because each is expected to BE a timelock contract rather than to sit
    /// behind one here -- see the contract header's caveat on what happens when one is not.
    /// @dev THE CURATOR'S DELAY IS TWO CANON ROWS COLLAPSED INTO ONE NUMBER (D72). With the queue
    /// rented, `cancel()` is available for the whole scheduled period, so the delay IS the veto
    /// window. It is bounded above by `grant` in practice -- see the contract header.
    struct Delays {
        uint32 curator;
        uint32 grant; // before a NEW holder of any of the five roles takes effect; lands 5 days after deploy
    }

    /// @notice `expiration()` outside the compiled range `(0, MAX_EXECUTION_WINDOW]`.
    /// @dev ZERO IS THE VALUE A MISSING OR MISSPELLED TOML KEY PARSES TO, and it is the one that
    /// must never land: a scheduled operation would expire in the same block it became valid, so
    /// nothing the Curator scheduled could ever be executed. Nothing downstream refuses it --
    /// `AccessManager` reads `expiration()` as a plain number.
    error ExpirationOutOfRange(uint32 expiration);

    /// @notice One of the four roles below the Admin is appointed to the zero address.
    /// @dev NOTHING DOWNSTREAM REFUSES THESE FOUR. `AccessManager` grants a role to `address(0)`
    /// without complaint, so a zero Guardian deploys as a protocol with no pause and no veto, and
    /// a zero Owner as one where nobody can ever appoint a Curator -- both reading as fully wired.
    /// @dev THE ADMIN IS NOT CHECKED HERE, AND A GUARD FOR IT WOULD BE DEAD CODE. `AccessManager`'s
    /// own constructor runs BEFORE this body and refuses a zero initial admin with
    /// `AccessManagerInvalidInitialAdmin` -- AGENTS.md section 11's rule, which says to delete a
    /// guard that cannot fire rather than reach it. The Owner used to be that initial admin and is
    /// not any more, which is exactly why it now needs a clause of its own.
    error ZeroAppointment();

    /// @notice A binder called a second time for the same target class.
    error AlreadyBound();

    /// @notice A target handed to one of the binders carries no code.
    error TargetHasNoCode(address target);

    /// @notice Canon's Owner: appoints and revokes the Curator and the Allocator. It is NOT
    /// `ADMIN_ROLE`; the Admin is a separate tier above it.
    /// @dev ID 4, APPENDED, RATHER THAN RENUMBERING THE ROLES BELOW. The Owner used to BE role 0;
    /// taking a fresh id at the end keeps the Curator, Allocator and Guardian at the ids they have
    /// always had, so no id silently changes meaning between revisions -- AGENTS.md section 12.
    uint64 public constant OWNER_ROLE = 4;
    uint64 public constant CURATOR_ROLE = 1;
    uint64 public constant ALLOCATOR_ROLE = 2;
    uint64 public constant GUARDIAN_ROLE = 3;

    /// @notice The contract executor `VifiKeeper` holds (D112): the core's pool-touching doors and
    /// the factory's admission admit it, and nothing else. A contract role, not a sixth canon
    /// principal. Administered by `ADMIN_ROLE`, `AccessManager`'s default.
    uint64 public constant KEEPER_ROLE = 5;

    /// @notice The compiled ceiling on canon's execution window, which config may tighten and
    /// never loosen (D77). Seven days is `AccessManager`'s own default and canon's G-49 ceiling;
    /// the configured value is canon's 1 day (#149).
    uint32 internal constant MAX_EXECUTION_WINDOW = 7 days;

    uint32 internal immutable i_executionWindow;

    /// @notice Whether `bindMetaVifi` has run. It freezes the BINDER, not the mapping.
    bool public metaVifiBound;

    /// @notice Whether `bindFactory` has run.
    bool public factoryBound;

    /// @notice Whether `bindKeeper` has run.
    bool public keeperBound;

    /// @dev The appointment, the role tree, the veto wiring and the grant delays, all at
    /// construction. `AccessManager` grants `ADMIN_ROLE` to `a.admin` itself.
    /// @dev NO GRANT IS FORCED. Each appointed address receives exactly the one role it is appointed
    /// to, and in particular the Curator is NOT made an Allocator. Forcing it would violate the role
    /// definition: every Curator would reach all six Allocator doors -- `pushToHub`, `pullFromHub`,
    /// `addDepth`, `removeDepth` (both on `VifiKeeper`), `deployIdle` and `deployHubToHeadroom`,
    /// whether or not anyone
    /// meant it to.
    /// @dev WHAT THIS DOES NOT PREVENT. `AccessManager` lets one principal hold several roles, and
    /// the Owner administers both the Curator and the Allocator role, so it may appoint a Curator
    /// as an Allocator too. Nothing here stops that; stopping it would need purpose-built code in
    /// `_grantRole`, which is the machinery D69 rents unmodified.
    /// @dev CANON'S DEFEND ESCALATION NEEDS NO DUAL APPOINTMENT. `deployHubToHeadroom` is mapped to
    /// the Allocator here, but `MetaVifi` gates it with canon's own
    /// `onlyAllocatorWithinCapOrCurator`, which passes any Curator above the cap without a grant
    /// from this table and without waiting the Curator's delay. What a dual appointment adds is the
    /// other five Allocator doors; at the defend door that principal takes the Curator branch.
    /// @dev THE ROLE ADMINS ARE WRITTEN OUT IN FULL, INCLUDING THE TWO THAT EQUAL `AccessManager`'s
    /// DEFAULT. `OWNER_ROLE` and `GUARDIAN_ROLE` would be administered by `ADMIN_ROLE` without a
    /// call; stating them emits `RoleAdminChanged` for each, so the whole tree is readable from
    /// the deployment's own event log rather than half of it being implicit.
    constructor(Appointment memory a, Delays memory d, uint32 executionWindow_) AccessManager(a.admin) {
        // `a.admin` is absent deliberately -- see `ZeroAppointment`.
        if (a.owner == address(0) || a.curator == address(0) || a.allocator == address(0) || a.guardian == address(0)) {
            revert ZeroAppointment();
        }
        if (executionWindow_ == 0 || executionWindow_ > MAX_EXECUTION_WINDOW) {
            revert ExpirationOutOfRange(executionWindow_);
        }

        i_executionWindow = executionWindow_;

        _grantRole(OWNER_ROLE, a.owner, 0, 0);
        _grantRole(CURATOR_ROLE, a.curator, 0, d.curator);
        _grantRole(ALLOCATOR_ROLE, a.allocator, 0, 0);
        _grantRole(GUARDIAN_ROLE, a.guardian, 0, 0);

        _setRoleAdmin(OWNER_ROLE, ADMIN_ROLE);
        _setRoleAdmin(CURATOR_ROLE, OWNER_ROLE);
        _setRoleAdmin(ALLOCATOR_ROLE, OWNER_ROLE);
        _setRoleAdmin(GUARDIAN_ROLE, ADMIN_ROLE);

        // Canon's veto, wired literally: the Guardian may `cancel()` anything the Curator or the
        // Allocator has queued. It reaches neither tier above them -- see the contract header.
        _setRoleGuardian(CURATOR_ROLE, GUARDIAN_ROLE);
        _setRoleGuardian(ALLOCATOR_ROLE, GUARDIAN_ROLE);

        _setGrantDelay(ADMIN_ROLE, d.grant);
        _setGrantDelay(OWNER_ROLE, d.grant);
        _setGrantDelay(CURATOR_ROLE, d.grant);
        _setGrantDelay(ALLOCATOR_ROLE, d.grant);
        _setGrantDelay(GUARDIAN_ROLE, d.grant);
    }

    /// @notice Writes the role-to-selector mapping onto the core. The binder runs once; the
    /// mapping it writes does not stay frozen.
    /// @dev THE TABLE IS COMPILED RATHER THAN PASSED IN, and that is AGENTS.md section 8's rule
    /// applied to a permission map: a selector list assembled in a deploy script drifts silently
    /// when a signature changes, while `MetaVifi.pushToHub.selector` is a build error the moment
    /// the function it names stops existing. It also makes the initial role matrix a property of
    /// this contract that a test can assert against.
    /// @dev "RUNS ONCE" IS NOT "WRITE-ONCE". Refusing a second call stops this binder from being
    /// re-run; it does not stop the Admin changing what it wrote. `setTargetFunctionRole` remaps
    /// any selector, `setTargetClosed` shuts the target, and both take effect instantly because
    /// the target admin delay is zero. An earlier revision of this docblock said "what is frozen
    /// is which role opens which door". That was false.
    /// @dev SELECTORS NOT NAMED HERE KEEP `AccessManager`'s DEFAULT, WHICH IS `ADMIN_ROLE`, so a
    /// newly added external function is Admin-only until it is mapped -- fail-closed. `terminate`
    /// is the deliberate exception and appears in no list: its collateral arm is canon's
    /// "mandatory and unvetoable" (`core-maths.md:429`), so the core carries that door's two-armed
    /// guard itself.
    /// @dev IT IS TWO BINDERS AND NOT ONE because a core exists and is governed before a factory
    /// is constructed against it, and a deployment may hold a core with no factory at all.
    /// @param metaVifi The core, which holds custody and the gated operations.
    function bindMetaVifi(address metaVifi) external onlyAuthorized {
        if (metaVifiBound) revert AlreadyBound();
        if (metaVifi.code.length == 0) revert TargetHasNoCode(metaVifi);
        metaVifiBound = true;

        // The two one-shot pointer doors are STRUCTURAL WIRING, so they are the Admin's, not the
        // Owner's -- which leaves the Owner no door on the core at all. They stay once-only in the
        // core itself, so not even the Admin may rotate a bound pointer (#119). Mapping them to
        // `ADMIN_ROLE` equals the default; it is written anyway so the event log states it.
        // `expansion` and `contraction` are deliberately absent: they are permissionless (D105),
        // and a selector left unmapped here would fall to `ADMIN_ROLE`, but the core never asks
        // governance about them.
        bytes4[] memory adminSelectors = new bytes4[](2);
        adminSelectors[0] = MetaVifi.setFloatStrategy.selector;
        adminSelectors[1] = MetaVifi.setFactory.selector;
        _bind(metaVifi, adminSelectors, ADMIN_ROLE);

        // `setAdapter` is canon's `listAdapter` (`vificore:1595`), a Curator admission.
        bytes4[] memory curatorSelectors = new bytes4[](2);
        curatorSelectors[0] = MetaVifi.setAdapter.selector;
        // The parked-book floors are risk parameters, which is the Curator's column (owner
        // follow-up, 2026-09-23); the premium limit below is the Allocator's market view.
        curatorSelectors[1] = MetaVifi.setOtcFloors.selector;
        _bind(metaVifi, curatorSelectors, CURATOR_ROLE);

        // The deploy/withdraw surface. Only an Allocator passes these four through this table. The
        // Curator's above-cap pass on `deployHubToHeadroom` is not a row here: `MetaVifi`'s
        // `onlyAllocatorWithinCapOrCurator` grants it, because one selector maps to one role id.
        bytes4[] memory allocatorSelectors = new bytes4[](5);
        allocatorSelectors[0] = MetaVifi.pushToHub.selector;
        allocatorSelectors[1] = MetaVifi.pullFromHub.selector;
        allocatorSelectors[2] = MetaVifi.deployIdle.selector;
        allocatorSelectors[3] = MetaVifi.deployHubToHeadroom.selector;
        allocatorSelectors[4] = MetaVifi.setOtcPremiumLimit.selector;
        _bind(metaVifi, allocatorSelectors, ALLOCATOR_ROLE);

        // The doors that touch the pool, and so run inside `VifiKeeper`'s lock (D104). The keeper
        // carries the Allocator's gate on the depth pair and the Curator's on the governance door;
        // the core admits the keeper alone (D112-D114).
        // The realization pair joins them: both can run the raise, which prices a closure off live
        // reserves, so they take the same fresh lock the rule door does (D114).
        // The four Guarantor doors join them too (D115): the ssAMM hook settles inside the keeper's
        // lock, and the keeper names its own caller as the owner, so the core must admit it alone.
        bytes4[] memory keeperSelectors = new bytes4[](10);
        keeperSelectors[0] = MetaVifi.addDepth.selector;
        keeperSelectors[1] = MetaVifi.removeDepth.selector;
        keeperSelectors[2] = MetaVifi.declareTermination.selector;
        keeperSelectors[3] = MetaVifi.enforceTermination.selector;
        keeperSelectors[4] = MetaVifi.realizeForLoss.selector;
        keeperSelectors[5] = MetaVifi.markYield.selector;
        keeperSelectors[6] = MetaVifi.addLiquidity.selector;
        keeperSelectors[7] = MetaVifi.requestRemoveLiquidity.selector;
        keeperSelectors[8] = MetaVifi.removeLiquidity.selector;
        keeperSelectors[9] = MetaVifi.claimBook.selector;
        _bind(metaVifi, keeperSelectors, KEEPER_ROLE);

        // The emergency stop and the co-sign. The Guardian carries no execution delay, because a
        // stop that had to be scheduled would arrive after the emergency.
        bytes4[] memory guardianSelectors = new bytes4[](2);
        guardianSelectors[0] = MetaVifi.pause.selector;
        guardianSelectors[1] = MetaVifi.cosignTermination.selector;
        _bind(metaVifi, guardianSelectors, GUARDIAN_ROLE);
    }

    /// @notice Writes canon's admission onto the currency factory. Runs once; see `bindMetaVifi`
    /// for why that does not freeze the mapping.
    /// @dev `MetaVifi.registerCurrency` keeps its own `onlyFactory` gate and is deliberately NOT
    /// mapped: it is reachable only through this door, and mapping it too would put a second,
    /// separately-rotatable answer on the same admission.
    /// @param factory The currency factory, whose `createCurrency` is canon's admission.
    function bindFactory(address factory) external onlyAuthorized {
        if (factoryBound) revert AlreadyBound();
        if (factory.code.length == 0) revert TargetHasNoCode(factory);
        factoryBound = true;

        // The keeper's, not the Curator's: genesis mints inside the keeper's lock (D104), and
        // `VifiKeeper.createCurrency` carries the Curator's gate (D112).
        bytes4[] memory admissionSelectors = new bytes4[](1);
        admissionSelectors[0] = ViFiFactory.createCurrency.selector;
        _bind(factory, admissionSelectors, KEEPER_ROLE);
    }

    /// @notice Grants `KEEPER_ROLE` to the lock opener and maps its gated entries to the roles the
    /// core and factory used before (D112). Runs once; see `bindMetaVifi` for why that does not
    /// freeze the mapping.
    /// @dev `realizeForLoss`, `markYield` and `enforceTermination` stay unmapped and are ungated on
    /// the keeper, as on the core. So do the four Guarantor doors, which act for their caller. `declareTermination` is unmapped too: the keeper checks
    /// `isCurator` itself, because canon keeps termination out of the timelocked set.
    /// @param keeper The `VifiKeeper`.
    function bindKeeper(address keeper) external onlyAuthorized {
        if (keeperBound) revert AlreadyBound();
        if (keeper.code.length == 0) revert TargetHasNoCode(keeper);
        keeperBound = true;

        _grantRole(KEEPER_ROLE, keeper, 0, 0);

        bytes4[] memory curatorSelectors = new bytes4[](1);
        curatorSelectors[0] = VifiKeeper.createCurrency.selector;
        _bind(keeper, curatorSelectors, CURATOR_ROLE);

        bytes4[] memory allocatorSelectors = new bytes4[](2);
        allocatorSelectors[0] = VifiKeeper.addDepth.selector;
        allocatorSelectors[1] = VifiKeeper.removeDepth.selector;
        _bind(keeper, allocatorSelectors, ALLOCATOR_ROLE);
    }

    /// @inheritdoc IVifiGovernance
    /// @dev THE ONE PREDICATE, because it is the one with consumers: `MetaVifi` reads it for the
    /// defend-cap escalation and for the governance arm of `terminate`. The Owner, Allocator and
    /// Guardian predicates this contract used to carry had none and were removed.
    function isCurator(address account) external view returns (bool) {
        (bool isMember,) = hasRole(CURATOR_ROLE, account);
        return isMember;
    }

    /// @inheritdoc AccessManager
    /// @dev D73: canon's `validAt..validAt+1d` execution window, which `AccessManager` already
    /// implements as the staleness bound on a scheduled operation. Overriding one `view` is the
    /// whole of what canon's `submitAction`/pending-row/expiry design costs here.
    /// @dev `minSetback()` IS NOT OVERRIDDEN, and an earlier revision that did was wrong about what
    /// it bounded. It claimed to be the only bound on an Owner-level compromise shortening the
    /// Curator's delay. `minSetback()` is read only by `_setGrantDelay` and
    /// `_setTargetAdminDelay`; an execution-delay update passes a setback of zero
    /// (`_grantRole`, `withUpdate(executionDelay, 0)`), and revoke-then-grant resets the delay
    /// outright. OpenZeppelin's `5 days` is inherited.
    function expiration() public view override returns (uint32) {
        return i_executionWindow;
    }

    /// @dev `_setTargetFunctionRole` rather than the public `setTargetFunctionRole`, because the
    /// caller has already passed `onlyAuthorized` at the binder and the public form would re-run
    /// it per call.
    function _bind(address target, bytes4[] memory selectors, uint64 roleId) internal {
        for (uint256 i = 0; i < selectors.length; i++) {
            _setTargetFunctionRole(target, selectors[i], roleId);
        }
    }
}
