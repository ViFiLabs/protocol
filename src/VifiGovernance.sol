// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AccessManager} from "@openzeppelin/contracts/access/manager/AccessManager.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {IAYCRegistry, MAX_CURATOR_DELAY} from "src/interfaces/core/IAYCRegistry.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";

/// @notice The protocol's access model: OpenZeppelin's AccessManager plus a small veneer that names the
/// protocol's roles, answers isCurator, sets the execution window and binds the role tables.
/// @dev The admission timelock, the Guardian's veto, the execution window and the queue are all AccessManager
/// state: a role's execution delay, cancel through setRoleGuardian, expiration, and schedule and execute.
/// @dev A separate deployment, not a module of MetaVifi. MetaVifi and VifiKeeper do not inherit
/// AccessManaged, so no admin can repoint them with setAuthority; they hold an immutable pointer here and ask
/// canCall. canCall reports immediate for a call the manager makes during execute, so a consumer's
/// require(immediate) honours both a direct call and a scheduled one.
///
/// # Roles
///
///   ADMIN_ROLE (0) ─┬─ administers ─▶ OWNER_ROLE ─┬─ administers ─▶ CURATOR_ROLE
///                   │                             └─ administers ─▶ ALLOCATOR_ROLE
///                   └─ administers ─▶ GUARDIAN_ROLE
///
/// The Admin holds structure: every lever AccessManager restricts to ADMIN_ROLE by default, the binders, and
/// the core's one-shot pointer setters. None of those levers is sealed or overridden here.
///
/// The keeper holds no role. The core admits VifiKeeper by the address MetaVifi.setKeeper binds once, so no
/// lever here can block or open the keeper's functions.
///
/// The Owner appoints and revokes the Curator and the Allocator, sets vifiUSDC's fees and collects the
/// manager fees they accrue. That collection is its only function on MetaVifi.
///
/// The Admin, not the Owner, administers the Guardian. Revocation is instant, so an Owner that could revoke
/// the Guardian could remove the pause and the veto in the same transaction as whatever it did next.
///
/// Holding ADMIN_ROLE or OWNER_ROLE is the power to appoint, not to act: neither passes a Curator- or
/// Allocator-gated function without first being granted that role, after the grant delay.
///
/// # Operator notes, not enforced on-chain
///
/// The Owner and the Admin are expected to be timelock or multisig contracts, and nothing checks. Both act
/// with no execution delay, and the Guardian's veto covers only the Curator and the Allocator.
///
/// Set the grant delay at least as long as the Curator's delay. The Owner may revoke a Curator and re-grant
/// it with any execution delay up to MAX_CURATOR_DELAY, waiting only the grant delay.
///
/// A grant delay takes effect five days after it is set, OpenZeppelin's minimum setback. This holds for the
/// constructor's first setting and for each later change by the Admin. Until then a grant delay reads its
/// old value, which is zero before the first setting.
///
/// Nothing in the role table is write-once. The binders refuse a second run, but the Admin can remap any
/// selector, close any target or unwire the Guardian's veto at once, since every target admin delay is zero.
///
/// One principal may hold several roles. Nothing here forces or prevents it; see the constructor.
contract VifiGovernance is AccessManager, IVifiGovernance {
    /// @notice The five role holders a deployment appoints.
    /// @dev There is no keeper principal. markYield, realizeForLoss and convertExcessHeadroom are
    /// permissionless; the first two run through VifiKeeper, which the core admits by address, not by role.
    struct Appointment {
        address admin; // ADMIN_ROLE: structure -- the levers, the binders, the pointer setters
        address owner; // OWNER_ROLE: appoints and revokes the Curator and the Allocator; owns the vault's fees
        address curator; // parameters, admissions and the termination door
        address allocator; // the deploy and withdraw functions, within its own cap
        address guardian; // the pause and the veto; administered by the Admin, not the Owner
    }

    /// @notice The Curator's execution delay and the grant delay every role shares, seconds.
    /// @dev Only the Curator is delayed. The Guardian acts at once because a stop must not wait, the
    /// Allocator because a defend responds to a market move, and the Admin and Owner because each is
    /// expected to be a timelock contract itself. The Curator's delay is also the Guardian's window to
    /// cancel; keep it at most the grant delay, as the contract header explains. It is at most MAX_CURATOR_DELAY.
    struct Delays {
        uint32 curator;
        uint32 grant; // before a new holder of any role takes effect; applies 5 days after it is set
    }

    /// @notice The execution window is zero or above MAX_EXECUTION_WINDOW.
    /// @dev Zero is what a missing config key parses to, and at zero a scheduled operation expires as it
    /// becomes valid, so nothing the Curator scheduled could execute.
    error ExpirationOutOfRange(uint32 expiration);

    /// @notice One of the four roles below the Admin is appointed to the zero address.
    /// @dev AccessManager grants a role to address(0) without complaint, so a zero Guardian would mean no
    /// pause and no veto, and a zero Owner no way to appoint a Curator. The Admin needs no check here:
    /// AccessManager's own constructor refuses a zero initial admin.
    error ZeroAppointment();

    /// @notice A binder called a second time for the same target class.
    error AlreadyBound();

    /// @notice A target handed to one of the binders carries no code.
    error TargetHasNoCode(address target);

    /// @notice The Owner: appoints and revokes the Curator and the Allocator. It is not ADMIN_ROLE; the
    /// Admin is a separate tier above it.
    /// @dev A role id never changes meaning, so the Owner takes the next free id.
    uint64 public constant OWNER_ROLE = 4;
    uint64 public constant CURATOR_ROLE = 1;
    uint64 public constant ALLOCATOR_ROLE = 2;
    uint64 public constant GUARDIAN_ROLE = 3;

    /// @notice The ceiling on the execution window, which config may tighten and never loosen. Seven days is
    /// AccessManager's own default.
    uint32 internal constant MAX_EXECUTION_WINDOW = 7 days;

    uint32 internal immutable i_executionWindow;

    /// @notice Whether bindMetaVifi has run. It freezes the binder, not the mapping.
    bool public metaVifiBound;

    /// @notice Whether bindKeeper has run.
    bool public keeperBound;

    /// @notice Whether bindVault has run.
    bool public vaultBound;

    /// @dev Sets the appointments, the role tree, the Guardian's veto and the grant delays. AccessManager
    /// grants ADMIN_ROLE to a.admin itself.
    /// @dev Each address receives only the role it is appointed to; in particular the Curator is not made an
    /// Allocator, which would hand every Curator the Allocator's functions. The Owner may still appoint one
    /// principal to both, and nothing here stops it.
    /// @dev A Curator needs no Allocator grant to defend: MetaVifi's defend gate on deployHubToHeadroom admits
    /// any Curator above the Allocator's cap, without the Curator's delay.
    /// @dev Every role admin is set explicitly, including the two that equal AccessManager's default, so the
    /// whole tree is readable from the deployment's event log.
    constructor(Appointment memory a, Delays memory d, uint32 executionWindow_) AccessManager(a.admin) {
        // a.admin is absent deliberately; see ZeroAppointment.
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

        // The Guardian may cancel anything the Curator or the Allocator has queued. It reaches
        // neither tier above them.
        _setRoleGuardian(CURATOR_ROLE, GUARDIAN_ROLE);
        _setRoleGuardian(ALLOCATOR_ROLE, GUARDIAN_ROLE);

        _setGrantDelay(ADMIN_ROLE, d.grant);
        _setGrantDelay(OWNER_ROLE, d.grant);
        _setGrantDelay(CURATOR_ROLE, d.grant);
        _setGrantDelay(ALLOCATOR_ROLE, d.grant);
        _setGrantDelay(GUARDIAN_ROLE, d.grant);
    }

    /// @notice Writes the role-to-selector mapping onto the core. The binder runs once; the mapping it writes
    /// does not stay frozen.
    /// @dev The table is compiled rather than passed in, so a renamed or removed function is a build error
    /// rather than a silently stale selector list.
    /// @dev Running once is not write-once: the Admin can still remap any selector with setTargetFunctionRole
    /// or shut the target with setTargetClosed, at once, since the target admin delay is zero.
    /// @dev A selector not named here keeps AccessManager's default, ADMIN_ROLE, so a new external function
    /// is Admin-only until it is mapped. The keeper's functions are in no list: the core admits the bound
    /// keeper by address. The keeper has its own binder because the core is governed before the keeper
    /// exists, and a deployment may have no keeper.
    /// @param metaVifi The core, which holds custody and the gated operations.
    function bindMetaVifi(address metaVifi) external onlyAuthorized {
        if (metaVifiBound) revert AlreadyBound();
        if (metaVifi.code.length == 0) revert TargetHasNoCode(metaVifi);
        metaVifiBound = true;

        // The three one-shot pointer setters are structural wiring, so they are the Admin's.
        // ADMIN_ROLE is the default; it is mapped so the event log states it. expansion and
        // contraction are absent on purpose: they are permissionless, and the core never asks.
        bytes4[] memory adminSelectors = new bytes4[](3);
        adminSelectors[0] = MetaVifi.setVault.selector;
        adminSelectors[1] = MetaVifi.setFactory.selector;
        adminSelectors[2] = MetaVifi.setKeeper.selector;
        _bind(metaVifi, adminSelectors, ADMIN_ROLE);

        // The Owner's one function on the core: collecting the manager fees. The Owner names the
        // recipient, so a collection relayed through execute does not pay this contract. Its other
        // function is vifiUSDC's setFees, in bindVault.
        bytes4[] memory ownerSelectors = new bytes4[](1);
        ownerSelectors[0] = MetaVifi.collectManagerFee.selector;
        _bind(metaVifi, ownerSelectors, OWNER_ROLE);

        // listAdapter is the delayed Curator admission. delistAdapter is its inverse for a fully
        // unwound venue, and stepAdapterCap moves a listed venue's cap and raises its gas caps; both take the
        // same delay.
        bytes4[] memory curatorSelectors = new bytes4[](8);
        curatorSelectors[0] = MetaVifi.listAdapter.selector;
        curatorSelectors[1] = MetaVifi.delistAdapter.selector;
        // The parked-book floors are risk parameters, which is the Curator's column; the OTC door
        // prices below are the Allocator's market view.
        curatorSelectors[2] = MetaVifi.setOtcFloors.selector;
        curatorSelectors[3] = MetaVifi.stepAdapterCap.selector;
        // The theta floor is a risk parameter too: raising it can start a termination clock, so it takes the
        // Curator's delay and stays open to the Guardian's cancel.
        curatorSelectors[4] = MetaVifi.setThetaMin.selector;
        // The forced delisting needs no answer from the venue, so it is the Curator's too, with the same delay.
        curatorSelectors[5] = MetaVifi.forceDelistAdapter.selector;
        // The recovery of a retired venue redeems it to the core, so it is the Curator's with the same delay.
        curatorSelectors[6] = MetaVifi.recoverRetiredVenue.selector;
        // The fee split between the vault and the Guarantors is a risk parameter, so it takes the Curator's delay
        // and stays open to the Guardian's cancel.
        curatorSelectors[7] = MetaVifi.setAlphaBps.selector;
        _bind(metaVifi, curatorSelectors, CURATOR_ROLE);

        // The deploy and withdraw functions, and the OTC door prices. Only an Allocator passes these
        // through this table. A Curator's above-cap pass on deployHubToHeadroom is granted by MetaVifi's
        // own defend gate instead, because one selector maps to one role id.
        bytes4[] memory allocatorSelectors = new bytes4[](5);
        allocatorSelectors[0] = MetaVifi.pushToHub.selector;
        allocatorSelectors[1] = MetaVifi.pullFromHub.selector;
        allocatorSelectors[2] = IAYCRegistry.deployIdle.selector;
        allocatorSelectors[3] = MetaVifi.deployHubToHeadroom.selector;
        allocatorSelectors[4] = MetaVifi.setOtcPrices.selector;
        _bind(metaVifi, allocatorSelectors, ALLOCATOR_ROLE);

        // The emergency stop and the co-sign. The Guardian carries no execution delay, because a
        // stop that had to be scheduled would arrive after the emergency.
        bytes4[] memory guardianSelectors = new bytes4[](2);
        guardianSelectors[0] = MetaVifi.pause.selector;
        guardianSelectors[1] = MetaVifi.cosignTermination.selector;
        _bind(metaVifi, guardianSelectors, GUARDIAN_ROLE);
    }

    /// @notice Maps VifiKeeper's gated entries to roles: createCurrency and writeDown to the Curator, addDepth
    /// and removeDepth to the Allocator. Runs once; see bindMetaVifi for why that does not freeze the mapping.
    /// @dev Grants the keeper nothing. The core and the factory admit it by the address MetaVifi.setKeeper
    /// binds once, so no lever here can take its functions away.
    /// @dev The keeper's other entries stay unmapped. realizeForLoss, markYield, enforceTermination and the
    /// Guarantor entries are ungated; declareTermination checks isCurator itself, because termination is not
    /// a timelocked action.
    /// @param keeper The VifiKeeper.
    function bindKeeper(address keeper) external onlyAuthorized {
        if (keeperBound) revert AlreadyBound();
        if (keeper.code.length == 0) revert TargetHasNoCode(keeper);
        keeperBound = true;

        // writeDown takes the Curator's delay, so the Guardian can cancel it. It sits on the keeper and not on the
        // core because a write-down past the vault's claim raises, which needs a lock.
        bytes4[] memory curatorSelectors = new bytes4[](2);
        curatorSelectors[0] = VifiKeeper.createCurrency.selector;
        curatorSelectors[1] = VifiKeeper.writeDown.selector;
        _bind(keeper, curatorSelectors, CURATOR_ROLE);

        bytes4[] memory allocatorSelectors = new bytes4[](2);
        allocatorSelectors[0] = VifiKeeper.addDepth.selector;
        allocatorSelectors[1] = VifiKeeper.removeDepth.selector;
        _bind(keeper, allocatorSelectors, ALLOCATOR_ROLE);
    }

    /// @notice Maps vifiUSDC's two governed setters: setFees to the Owner, setEpochTiming to the Curator. Runs
    /// once; see bindMetaVifi for why that does not freeze the mapping.
    /// @dev The Owner is expected to be a timelock contract, so it carries no execution delay here. The
    /// Curator's delay applies to setEpochTiming as to every other Curator function.
    /// @param vault vifiUSDC, constructed against this contract.
    function bindVault(address vault) external onlyAuthorized {
        if (vaultBound) revert AlreadyBound();
        if (vault.code.length == 0) revert TargetHasNoCode(vault);
        vaultBound = true;

        bytes4[] memory ownerSelectors = new bytes4[](1);
        ownerSelectors[0] = VifiUSDC.setFees.selector;
        _bind(vault, ownerSelectors, OWNER_ROLE);

        bytes4[] memory curatorSelectors = new bytes4[](1);
        curatorSelectors[0] = VifiUSDC.setEpochTiming.selector;
        _bind(vault, curatorSelectors, CURATOR_ROLE);
    }

    /// @inheritdoc IVifiGovernance
    function isCurator(address account) external view returns (bool) {
        (bool isMember,) = hasRole(CURATOR_ROLE, account);
        return isMember;
    }

    /// @inheritdoc AccessManager
    /// @dev The configured execution window: how long a scheduled operation stays executable once valid.
    /// @dev minSetback is not overridden, so OpenZeppelin's five days applies. It bounds grant-delay and
    /// target-admin-delay changes, not a role's execution delay.
    function expiration() public view override returns (uint32) {
        return i_executionWindow;
    }

    /// @dev Every grant passes here: the constructor's, a new member's, and a re-grant of a member, which
    /// OpenZeppelin applies at once. A Curator delay above MAX_CURATOR_DELAY reverts, so a venue's freeze window,
    /// at least a day longer, leaves room to schedule a write-down for the day it is admitted.
    function _grantRole(uint64 roleId, address account, uint32 grantDelay, uint32 executionDelay)
        internal
        override
        returns (bool)
    {
        require(
            roleId != CURATOR_ROLE || executionDelay <= MAX_CURATOR_DELAY,
            Errors.Governance__CuratorDelayAboveMax(executionDelay, MAX_CURATOR_DELAY)
        );
        return super._grantRole(roleId, account, grantDelay, executionDelay);
    }

    /// @dev Uses the internal _setTargetFunctionRole: the binder has already passed onlyAuthorized, and the
    /// public form would re-check it per selector.
    function _bind(address target, bytes4[] memory selectors, uint64 roleId) internal {
        for (uint256 i = 0; i < selectors.length; i++) {
            _setTargetFunctionRole(target, selectors[i], roleId);
        }
    }
}
