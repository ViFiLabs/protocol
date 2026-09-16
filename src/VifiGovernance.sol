// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AccessManager} from "@openzeppelin/contracts/access/manager/AccessManager.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

/// @notice Canon's five-role access model, rented. This contract IS OpenZeppelin's
/// `AccessManager` (D69) plus the smallest veneer that lets the protocol read canon's roles
/// instead of role ids: four `uint64` constants, four membership predicates, two overridden
/// getters and two write-once binders.
/// @dev THE POINT IS HOW LITTLE IS HERE. Canon describes an admission timelock, a Guardian veto,
/// a 1-day execution window, per-role delays and a cancellation path. Every one of those is
/// `AccessManager` state already: the timelock is a role's execution delay, the veto is
/// `cancel()` reached through `setRoleGuardian`, the window is `expiration()`, and the queue is
/// `schedule`/`execute`. What this file adds is naming and two numbers.
/// @dev IT IS A SEPARATE DEPLOYMENT AND NOT A MODULE INSIDE `MetaVifi` (D68). The role store,
/// the appointment surface and the queue do not fit in the core's EIP-170 margin, and canon
/// anticipates the move -- the governance spec calls relocating the role store "an EIP-170
/// (bytecode-size) trade" and "the escape hatch if the core approaches the 24,576-byte limit".
/// @dev `MetaVifi` DOES NOT INHERIT `AccessManaged` AND MUST NOT (D70). `AccessManaged` carries
/// `setAuthority`, which lets an admin repoint a contract's whole governance layer at a manager
/// of its choosing -- an upgrade-shaped power over a protocol that is otherwise immutable. The
/// consumers here hold an immutable pointer at this contract and ask `canCall` instead.
/// @dev THE SCHEDULED PATH NEEDS NO HANDSHAKE ON THE CONSUMER SIDE. `AccessManager.canCall`
/// returns `immediate = true` when the caller is the manager itself mid-`execute`
/// (`AccessManager.sol:147-150`), so a consumer's plain `require(immediate)` honours both the
/// instant path and a scheduled execution delay without a `consumeScheduledOp` round trip.
contract VifiGovernance is AccessManager, IVifiGovernance {
    /// @notice The four role holders a deployment appoints, canon's role set less the Keeper.
    /// @dev THERE IS NO KEEPER ROLE AND THAT IS DELIBERATE. Canon's Keeper is the ABSENCE of a
    /// gate -- `markYield`, `realizeForLoss` and `convertExcessHeadroom` are permissionless
    /// because they are "mechanical, a cap not a judgment" (`core-maths.md:419`). Minting a role
    /// for it would turn a permissionless entry point into a gated one and invert canon.
    struct Appointment {
        address owner; // ADMIN_ROLE; the DAO timelock or Safe that appoints everyone else
        address curator; // parameters, admissions, the escalated defend and the termination door
        address allocator; // the deploy/withdraw surface, inside its own state-relative cap
        address guardian; // the pause and the veto; acts instantly by construction
    }

    /// @notice Per-role execution delays plus the one grant delay, seconds.
    /// @dev THE CURATOR'S DELAY IS TWO CANON ROWS COLLAPSED INTO ONE NUMBER (D72). Canon prints
    /// an admission timelock and a Guardian veto window separately because it assumed an in-core
    /// pending store with an explicit veto period. With the queue rented, `cancel()` is available
    /// for the whole scheduled period, so the delay IS the veto window -- one value, not two.
    /// @dev ZERO IS A LEGITIMATE VALUE HERE AND IS WHAT A TESTNET SETS, unlike every window in
    /// the constructor below. A zero delay does not misconfigure anything; it says the role acts
    /// instantly, which is exactly right for the Guardian and is the honest testnet posture for
    /// the rest. What it does NOT do is deliver canon's threat model -- see the contract header
    /// of `script/helpers/Deploy.sol` and `DESIGN-governance.md`'s closing section.
    /// @dev `grant` DOES NOT TAKE EFFECT AT DEPLOYMENT, AND THAT IS THE RENTED MACHINERY, NOT A
    /// BUG HERE. `_setGrantDelay` routes through `Time.withUpdate`, which schedules EVERY delay
    /// change -- including the first one, off zero -- to land `minSetback()` in the future
    /// (`Time.sol:109`). So a deployment that configures a non-zero grant delay runs with NO
    /// grant delay for the first `minSetback` seconds, and `getRoleGrantDelay` reports zero until
    /// then. There is no path around it: the field is `private` in `AccessManager` and
    /// `_setGrantDelay` is its only writer, so avoiding the setback would mean forking the
    /// contract D69 rents precisely because it is audited and unmodified. The configured value
    /// is zero, which makes this inert for the deployment that exists; a deployment that wants a
    /// real grant delay from block one must wait out that window before relying on it.
    struct Delays {
        uint32 curator;
        uint32 allocator;
        uint32 guardian;
        uint32 owner;
        uint32 grant; // applies to every role, before a NEW holder's appointment takes effect
    }

    /// @notice `expiration()` outside the compiled range `(0, MAX_EXECUTION_WINDOW]`.
    /// @dev ZERO IS THE VALUE A MISSING OR MISSPELLED TOML KEY PARSES TO, and it is the one that
    /// must never land: a scheduled operation would expire in the same block it became valid, so
    /// nothing the Curator scheduled could ever be executed. Nothing downstream refuses it --
    /// `AccessManager` reads `expiration()` as a plain number.
    error ExpirationOutOfRange(uint32 expiration);

    /// @notice `minSetback()` outside the compiled range `[MIN_SETBACK_FLOOR, MIN_SETBACK_CEILING]`.
    error MinSetbackOutOfRange(uint32 minSetback);

    /// @notice One of the three appointed roles is the zero address.
    /// @dev NOTHING DOWNSTREAM REFUSES THESE THREE. `AccessManager` grants a role to `address(0)`
    /// without complaint, so a zero Guardian deploys as a protocol with no pause and no veto
    /// that reads as fully wired.
    /// @dev THE OWNER IS NOT CHECKED HERE AND A GUARD FOR IT WOULD BE DEAD CODE. `AccessManager`'s
    /// own constructor runs BEFORE this body and already refuses a zero initial admin with
    /// `AccessManagerInvalidInitialAdmin`, so a fourth clause could never fire -- AGENTS.md
    /// section 11's rule, which says to delete such a guard rather than reach it.
    error ZeroAppointment();

    /// @notice A binder called a second time for the same target class.
    error AlreadyBound();

    /// @notice A target handed to one of the binders carries no code.
    error TargetHasNoCode(address target);

    /// @notice Canon's Owner. It IS `AccessManager.ADMIN_ROLE` rather than a fifth role beside
    /// it, which is what makes the rented `onlyAuthorized` appointment surface mean "the Owner"
    /// with nothing written here.
    uint64 public constant OWNER_ROLE = ADMIN_ROLE;
    uint64 public constant CURATOR_ROLE = 1;
    uint64 public constant ALLOCATOR_ROLE = 2;
    uint64 public constant GUARDIAN_ROLE = 3;

    /// @notice The compiled ceiling on canon's execution window, which config may tighten and
    /// never loosen (D77). Seven days is `AccessManager`'s own default and canon's G-49 ceiling;
    /// the configured value is canon's 1 day (#149).
    uint32 internal constant MAX_EXECUTION_WINDOW = 7 days;

    /// @notice The compiled floor under `minSetback()`.
    /// @dev IT IS THE ONLY BOUND ON AN OWNER-LEVEL COMPROMISE SHORTENING THE CURATOR'S DELAY.
    /// `AccessManager` administers every execution delay from `ADMIN_ROLE`, so a compromised
    /// Owner can reduce the Curator's timelock -- but only after `minSetback()` has elapsed. At
    /// zero that bound is vacuous and the timelock can be collapsed in the same transaction as
    /// the compromise. A day is the shortest span in which a Guardian can plausibly notice.
    uint32 internal constant MIN_SETBACK_FLOOR = 1 days;

    /// @notice The compiled ceiling over `minSetback()`, and it is NOT symmetry for its own sake.
    /// @dev `Time.withUpdate` sets the setback to `max(minSetback, decrease)` (`Time.sol:109`),
    /// so the floor applies to delay INCREASES exactly as it does to decreases. A large value
    /// therefore delays the defensive retune -- lengthening a timelock after a scare -- just as
    /// long as it delays the dangerous one, which makes an unbounded setback a hazard rather
    /// than a safety margin.
    uint32 internal constant MIN_SETBACK_CEILING = 7 days;

    uint32 internal immutable i_executionWindow;
    uint32 internal immutable i_minSetback;

    /// @notice Whether `bindMetaVifi` has run. The selector table is write-once.
    bool public metaVifiBound;

    /// @notice Whether `bindFactory` has run.
    bool public factoryBound;

    /// @dev The appointment, the delays and the two windows, all at construction. `AccessManager`
    /// grants `ADMIN_ROLE` to `a.owner` for us; the other three grants and the veto wiring are
    /// the whole of what is added.
    /// @dev THE CURATOR IS GRANTED THE ALLOCATOR ROLE TOO, and that is `deployHubToHeadroom`'s
    /// non-uniform gate rather than a widening by accident. `AccessManager` maps one selector to
    /// exactly one role id, while canon wants Allocator-within-cap OR Curator-without. The
    /// selector takes `ALLOCATOR_ROLE`, the Curator holds that role, and `MetaVifi` skips its
    /// state-relative cap for a caller `isCurator` reports true for. The cap is 25% of `E_U`,
    /// which no external authority can evaluate, so it cannot move out of the core.
    constructor(Appointment memory a, Delays memory d, uint32 executionWindow_, uint32 minSetback_)
        AccessManager(a.owner)
    {
        // `a.owner` is absent deliberately -- see `ZeroAppointment`. The base constructor above
        // has already refused a zero admin by the time this line runs.
        if (a.curator == address(0) || a.allocator == address(0) || a.guardian == address(0)) {
            revert ZeroAppointment();
        }
        if (executionWindow_ == 0 || executionWindow_ > MAX_EXECUTION_WINDOW) {
            revert ExpirationOutOfRange(executionWindow_);
        }
        if (minSetback_ < MIN_SETBACK_FLOOR || minSetback_ > MIN_SETBACK_CEILING) {
            revert MinSetbackOutOfRange(minSetback_);
        }

        i_executionWindow = executionWindow_;
        i_minSetback = minSetback_;

        // The Owner is already a member (AccessManager's constructor), so this second grant only
        // carries its execution delay. `_grantRole` updates a sitting member's delay in place.
        _grantRole(OWNER_ROLE, a.owner, 0, d.owner);
        _grantRole(CURATOR_ROLE, a.curator, 0, d.curator);
        _grantRole(ALLOCATOR_ROLE, a.allocator, 0, d.allocator);
        _grantRole(GUARDIAN_ROLE, a.guardian, 0, d.guardian);
        _grantRole(ALLOCATOR_ROLE, a.curator, 0, d.curator);

        // Canon's veto, wired literally: the Guardian may `cancel()` anything the two scheduling
        // roles have queued. The Guardian is deliberately given no role guardian of its own --
        // it keeps `ADMIN_ROLE` -- because an emergency stop whose own appointment a peer could
        // veto is not an emergency stop.
        _setRoleGuardian(CURATOR_ROLE, GUARDIAN_ROLE);
        _setRoleGuardian(ALLOCATOR_ROLE, GUARDIAN_ROLE);

        _setGrantDelay(CURATOR_ROLE, d.grant);
        _setGrantDelay(ALLOCATOR_ROLE, d.grant);
        _setGrantDelay(GUARDIAN_ROLE, d.grant);
    }

    /// @notice Writes canon's role-to-selector mapping onto the core, once.
    /// @dev THE TABLE IS COMPILED RATHER THAN PASSED IN, and that is AGENTS.md section 8's rule
    /// applied to a permission map: a selector list assembled in a deploy script is a lookup that
    /// drifts silently when a signature changes, while `MetaVifi.pushToHub.selector` is a build
    /// error the moment the function it names stops existing. It also means the role matrix is a
    /// property of this contract that a test can assert against, rather than a property of
    /// whichever script last ran.
    /// @dev WRITE-ONCE, LIKE THE CORE'S OWN BINDERS. Re-mapping a selector to a different role is
    /// the one governance change no timelock protects, because it changes who the timelock
    /// applies to. Rotating a HOLDER stays available through `grantRole` -- what is frozen is
    /// which role opens which door.
    /// @dev SELECTORS NOT NAMED HERE KEEP `AccessManager`'s DEFAULT, WHICH IS `ADMIN_ROLE`.
    /// A newly added external function is therefore Owner-only until it is mapped, which fails
    /// closed. `terminate` is the deliberate exception and appears in no list: its collateral
    /// arm is canon's "mandatory and unvetoable" (`core-maths.md:429`) and must stay
    /// permissionless, so the core carries that door's two-armed guard itself.
    /// @dev IT IS TWO BINDERS AND NOT ONE, because the two targets are deployed and gated
    /// independently: `MetaVifi` exists and is governed before a `ViFiFactory` is constructed
    /// against it, and a deployment may hold a core with no factory bound at all. One call taking
    /// both would force a factory address to exist before the core could be governed.
    /// @param metaVifi The core, which holds custody and the gated operations.
    function bindMetaVifi(address metaVifi) external onlyAuthorized {
        if (metaVifiBound) revert AlreadyBound();
        if (metaVifi.code.length == 0) revert TargetHasNoCode(metaVifi);
        metaVifiBound = true;

        // The three write-once pointer binders. Owner-gated AND still once-only in the core, so
        // not even the Owner may rotate a bound pointer -- #119's write-once binding.
        bytes4[] memory ownerSelectors = new bytes4[](3);
        ownerSelectors[0] = MetaVifi.setFloatStrategy.selector;
        ownerSelectors[1] = MetaVifi.setFactory.selector;
        ownerSelectors[2] = MetaVifi.setRouter.selector;
        _bind(metaVifi, ownerSelectors, OWNER_ROLE);

        // `setAdapter` is canon's `listAdapter` (`vificore:1595`), a Curator admission.
        bytes4[] memory curatorSelectors = new bytes4[](1);
        curatorSelectors[0] = MetaVifi.setAdapter.selector;
        _bind(metaVifi, curatorSelectors, CURATOR_ROLE);

        // The deploy/withdraw surface. `deployHubToHeadroom` is here rather than under the
        // Curator for the reason the constructor states: one selector, one role id, and the
        // escalation arm is a cap the core skips rather than a second mapping.
        bytes4[] memory allocatorSelectors = new bytes4[](6);
        allocatorSelectors[0] = MetaVifi.pushToHub.selector;
        allocatorSelectors[1] = MetaVifi.pullFromHub.selector;
        allocatorSelectors[2] = MetaVifi.addDepth.selector;
        allocatorSelectors[3] = MetaVifi.removeDepth.selector;
        allocatorSelectors[4] = MetaVifi.deployIdle.selector;
        allocatorSelectors[5] = MetaVifi.deployHubToHeadroom.selector;
        _bind(metaVifi, allocatorSelectors, ALLOCATOR_ROLE);

        // The emergency stop. The Guardian is the one role canon gives no execution delay, and
        // this is why: a stop that had to be scheduled would arrive after the emergency.
        bytes4[] memory guardianSelectors = new bytes4[](2);
        guardianSelectors[0] = MetaVifi.pause.selector;
        guardianSelectors[1] = MetaVifi.cosignTermination.selector;
        _bind(metaVifi, guardianSelectors, GUARDIAN_ROLE);
    }

    /// @notice Writes canon's admission onto the currency factory, once.
    /// @dev `MetaVifi.registerCurrency` keeps its own `onlyFactory` gate and is deliberately NOT
    /// mapped: it is reachable only through this door, and mapping it too would put a second,
    /// separately-rotatable answer on the same admission.
    /// @param factory The currency factory, whose `createCurrency` is canon's admission.
    function bindFactory(address factory) external onlyAuthorized {
        if (factoryBound) revert AlreadyBound();
        if (factory.code.length == 0) revert TargetHasNoCode(factory);
        factoryBound = true;

        bytes4[] memory admissionSelectors = new bytes4[](1);
        admissionSelectors[0] = ViFiFactory.createCurrency.selector;
        _bind(factory, admissionSelectors, CURATOR_ROLE);
    }

    /// @notice Whether `account` holds canon's Owner role.
    /// @dev THE VENEER IS A PREDICATE AND NOT AN ADDRESS GETTER, which is a deliberate departure
    /// from the spec's `governance.curator()` shape. `AccessManager` stores a role as a SET: the
    /// Owner may appoint two Curators, or none, at any time. A single-address getter would have
    /// to be a register this contract maintained alongside the set -- which means overriding
    /// `_grantRole`/`_revokeRole` and modifying the machinery D69 rents precisely because it is
    /// audited and unmodified -- and it would be a silent lie the moment a second holder existed.
    /// A predicate reads the rented state directly, so it cannot disagree with it and it follows
    /// a rotation in the same transaction.
    function isOwner(address account) external view returns (bool) {
        return _isMember(OWNER_ROLE, account);
    }

    /// @notice Whether `account` holds canon's Curator role. This is the predicate `MetaVifi`
    /// reads for the defend-cap escalation.
    function isCurator(address account) external view returns (bool) {
        return _isMember(CURATOR_ROLE, account);
    }

    /// @notice Whether `account` holds canon's Allocator role. The Curator holds it too, by
    /// construction -- see the constructor's note on `deployHubToHeadroom`.
    function isAllocator(address account) external view returns (bool) {
        return _isMember(ALLOCATOR_ROLE, account);
    }

    /// @notice Whether `account` holds canon's Guardian role.
    function isGuardian(address account) external view returns (bool) {
        return _isMember(GUARDIAN_ROLE, account);
    }

    /// @inheritdoc AccessManager
    /// @dev D73: canon's `validAt..validAt+1d` execution window, which `AccessManager` already
    /// implements as the staleness bound on a scheduled operation. Overriding one `view` is the
    /// whole of what canon's `submitAction`/pending-row/expiry design costs here.
    function expiration() public view override returns (uint32) {
        return i_executionWindow;
    }

    /// @inheritdoc AccessManager
    function minSetback() public view override returns (uint32) {
        return i_minSetback;
    }

    /// @dev Membership without the execution delay `hasRole` also returns. Every caller here
    /// wants the boolean alone, and dropping the delay on the floor at four call sites is what
    /// keeps the predicates one line each.
    function _isMember(uint64 roleId, address account) internal view returns (bool) {
        (bool isMember,) = hasRole(roleId, account);
        return isMember;
    }

    /// @dev `_setTargetFunctionRole` rather than the public `setTargetFunctionRole`, because the
    /// caller has already passed `onlyAuthorized` at the binder and the public form would
    /// re-run it per call.
    function _bind(address target, bytes4[] memory selectors, uint64 roleId) internal {
        for (uint256 i = 0; i < selectors.length; i++) {
            _setTargetFunctionRole(target, selectors[i], roleId);
        }
    }
}
