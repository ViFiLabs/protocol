// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {BaseAYCAdapterHarness} from "test/utils/BaseAYCAdapterHarness.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The gates `VifiGovernance` opens on a real core and factory: which role reaches which
/// selector, what an unauthorized caller is told, and the ordering that decides WHICH refusal a
/// caller meets when more than one applies. `test/Governance.t.sol` covers the governance
/// contract on its own; nothing here re-tests that.
/// @dev THIS IS THE ONE SUITE THAT HOLDS FIVE DISTINCT ROLE HOLDERS. Every other suite runs
/// through `ForkFixture._deployGovernedCore`, which appoints the test contract to all five roles
/// so that a test about the impairment waterfall does not acquire an opinion about role
/// separation. The separation itself is asserted only here.
/// @notice The write-down door of the core and the keeper, written as an interface so that the suite compiles against
/// the code before it
interface IWriteDownDoor {
    function writeDown(address venue, uint256 w, bytes32 evidence) external;
}

contract GovernanceGatesTest is ForkFixture {
    bytes4 internal constant WRITE_DOWN = bytes4(keccak256("writeDown(address,uint256,bytes32)"));
    bytes4 internal constant FORCE_DELIST = bytes4(keccak256("forceDelistAdapter(address)"));
    bytes4 internal constant RECOVER_RETIRED = bytes4(keccak256("recoverRetiredVenue(address)"));
    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    VifiUSDC internal vault;

    address internal admin = makeAddr("admin");
    address internal owner = makeAddr("owner");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();

        governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: admin, owner: owner, curator: curator, allocator: allocator, guardian: guardian
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        metaVifi = MetaVifi(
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
        factory = _deployFactory(metaVifi);
        vault = newVault(address(metaVifi), Addresses.USDC, address(governance), 7 days, 14 days);

        // The binders are the ADMIN's: structure, not appointment.
        keeper = new VifiKeeper(
            address(governance),
            IPoolManager(Addresses.POOL_MANAGER),
            metaVifi,
            factory,
            ISignatureTransfer(Addresses.PERMIT2)
        );

        vm.startPrank(admin);
        governance.bindMetaVifi(address(metaVifi));
        governance.bindKeeper(address(keeper));
        metaVifi.setKeeper(address(keeper));
        governance.bindVault(address(vault));
        vm.stopPrank();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The role matrix, generated                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The acceptance criterion: every gated external against every role, asserting that
    /// exactly the mapped role reaches it. The table below is the only place a selector's
    /// expected role is written on the test side, and it is a hand-kept mirror of the compiled
    /// one in `VifiGovernance.bindMetaVifi` -- two independently written statements of canon's
    /// mapping table, which is what makes disagreement between them a failure rather than a
    /// tautology.
    /// @dev IT IS DRIVEN OFF `canCall`, WHICH IS THE ORACLE THE CORE ITSELF READS.
    /// `MetaVifi._onlyGovernance` reverts unless `canCall` reports `immediate`, so a matrix built
    /// on `canCall` asserts exactly the predicate production consults -- and it can cover doors
    /// whose bodies need a whole funded protocol to reach, which a call-driven matrix could not.
    function test_roleMatrix_exactlyTheMappedRoleReachesEachGatedSelector() public view {
        bytes4[19] memory selectors = _gatedSelectors();
        uint64[19] memory expected = _expectedRoles();
        address[5] memory holders = [admin, owner, curator, allocator, guardian];
        uint64[5] memory roles = [
            governance.ADMIN_ROLE(),
            governance.OWNER_ROLE(),
            governance.CURATOR_ROLE(),
            governance.ALLOCATOR_ROLE(),
            governance.GUARDIAN_ROLE()
        ];
        bytes4 defendDoor = MetaVifi.deployHubToHeadroom.selector;

        for (uint256 s = 0; s < selectors.length; s++) {
            assertEq(
                governance.getTargetFunctionRole(address(metaVifi), selectors[s]),
                expected[s],
                "selector maps to its canon role"
            );

            for (uint256 r = 0; r < holders.length; r++) {
                (bool immediate,) = governance.canCall(holders[r], address(metaVifi), selectors[s]);

                // ONE way a holder passes THE TABLE: it holds the mapped role.
                //
                // THE CURATOR IS NOT A SECOND WAY THROUGH IT. It is not made an Allocator by
                // construction, so the table refuses it at all four Allocator selectors, including
                // `deployHubToHeadroom`, which stays mapped to the Allocator alone.
                //
                // NEITHER TIER ABOVE IS A WAY EITHER (D81). `AccessManager.hasRole` is plain
                // membership with no admin fallthrough, so the Admin passes only its own four
                // pointer doors and the Owner passes NONE -- the Owner's whole power is appointing
                // the Curator and the Allocator. Either reaches a Curator or Allocator door only
                // by being granted that role, which waits the role grant delay and emits an event.
                bool shouldPass = roles[r] == expected[s];
                assertEq(immediate, shouldPass, "the table admits exactly the mapped role");

                // THE ONE NAMED EXCEPTION IS AT A DOOR, NOT IN THE TABLE. `deployHubToHeadroom` carries
                // canon's `onlyAllocatorWithinCapOrCurator` (`vificore:153-155`), which admits a Curator
                // ahead of the table, uncapped. So for that selector ALONE the door's own predicate --
                // `isCurator`, or else the table -- is asserted to admit the Curator as well. Every other
                // door is held to the mapped role above, with no second way in.
                bool doorPasses = immediate || (selectors[s] == defendDoor && governance.isCurator(holders[r]));
                bool doorShouldPass = shouldPass || (selectors[s] == defendDoor && holders[r] == curator);
                assertEq(doorPasses, doorShouldPass, "the defend door alone also admits the Curator");
            }

            (bool strangerPasses,) = governance.canCall(stranger, address(metaVifi), selectors[s]);
            assertFalse(strangerPasses, "no unappointed address reaches a gated selector");
            assertFalse(governance.isCurator(stranger), "nor through the defend door's Curator branch");
        }
    }

    /// @dev THE HALF THAT ACTUALLY CATCHES A NEW DOOR, and the half a hand-kept array cannot
    /// be: the list of state-changing externals is read OFF THE COMPILED ABI over FFI, not
    /// written down here. Adding an external to `MetaVifi` therefore fails this test until the
    /// new door is either mapped to a role or named below as deliberately ungated. That is the
    /// acceptance criterion in as many words -- "a new ungated external should fail this test by
    /// construction" -- and it is the one property the matrix above cannot supply, because a
    /// selector nobody added to `_gatedSelectors` is simply never iterated.
    /// @dev VIEWS ARE FILTERED OUT BY THE SCRIPT, not by this test. They carry no authority, so
    /// a new one is not a governance change and must not fail a governance test.
    /// @dev THE ROLE TABLE ALONE CANNOT TELL AN ADMIN DOOR FROM AN UNGATED ONE, which is why this
    /// classifies against the hand-kept lists rather than by role. The three pointer doors map to
    /// `ADMIN_ROLE`, which is also `AccessManager`'s default for every unmapped selector -- so
    /// `setFactory` and `terminate` read identically in the table. What separates them is that the
    /// core runs `onlyGovernance` on one and not the other.
    /// @dev THE UNGATED SET IS CANON'S, NOT A CONVENIENCE. `convertExcessHeadroom` is keeper
    /// mechanics, "mechanical, a cap not a judgment" (`core-maths.md:419`). `markYield` and
    /// `realizeForLoss` are too, and stay permissionless on `VifiKeeper`, which opens a fresh lock
    /// for them. `terminate` is the collateral door, "mandatory and unvetoable" (`:429`), and
    /// carries its governance arm's guard internally rather than in the role table.
    /// `expansion`/`contraction` are permissionless (D105): v4's lock and the callback's payment
    /// check are their guards. The float pair, `registerCurrency` and the twelve keeper doors carry
    /// POINTER gates (`onlyVault`, `onlyFactory`, `onlyKeeper`), which are bindings rather
    /// than roles, so each must also be unmapped in the table (D112).
    function test_roleMatrix_everyStateChangingExternalIsClassified() public {
        string[] memory signatures = _stateChangingExternals();
        assertGt(signatures.length, 0, "the ABI read produced something");

        uint64 adminRole = governance.ADMIN_ROLE();
        uint256 gatedSeen;

        for (uint256 i = 0; i < signatures.length; i++) {
            bytes4 selector = bytes4(keccak256(bytes(signatures[i])));
            uint64 role = governance.getTargetFunctionRole(address(metaVifi), selector);

            if (_isDeliberatelyUngated(selector)) {
                // An ungated door must ALSO be unmapped, or the two statements disagree and a
                // reader cannot tell which one the protocol enforces.
                assertEq(role, adminRole, string.concat("ungated but mapped: ", signatures[i]));
                continue;
            }

            // Everything else must appear in the gated table, which is what makes a NEW external
            // fail: it is neither ungated nor listed, so this is the line it lands on.
            assertTrue(_isGated(selector), string.concat("unclassified external: ", signatures[i]));
            gatedSeen++;
        }

        assertEq(gatedSeen, _gatedSelectors().length, "every gated selector was reached from the ABI");
    }

    /// @dev Canon's admission sits on the factory and takes no role table (D112): the factory
    /// admits the core's bound keeper by address, and the Curator's gate is on
    /// `VifiKeeper.createCurrency`. So the factory's selector is unmapped and nobody reaches it
    /// through the table, the Admin included.
    function test_roleMatrix_theFactoryAdmissionIsUnmapped() public view {
        assertEq(
            governance.getTargetFunctionRole(address(factory), ViFiFactory.createCurrency.selector),
            governance.ADMIN_ROLE(),
            "createCurrency is unmapped"
        );
        assertEq(metaVifi.keeper(), address(keeper), "the factory's admission reads this keeper off the core");
    }

    /// @dev The keeper's own table (D112): the gated entries carry the roles the core and factory
    /// used before, and exactly those roles reach them. `realizeForLoss`, `markYield`,
    /// `enforceTermination`, `declareTermination`, the four Guarantor doors and `sweepssAMM` are
    /// unmapped: the Guarantor doors, the sweep and the first three are permissionless (the Guarantor doors act for their
    /// caller, D115), and `declareTermination` checks `isCurator` itself. The keeper itself holds
    /// no role.
    function test_roleMatrix_theKeepersEntriesCarryTheOldRoles() public view {
        bytes4[4] memory selectors = [
            VifiKeeper.createCurrency.selector,
            VifiKeeper.addDepth.selector,
            VifiKeeper.removeDepth.selector,
            WRITE_DOWN
        ];
        uint64[4] memory expected = [
            governance.CURATOR_ROLE(),
            governance.ALLOCATOR_ROLE(),
            governance.ALLOCATOR_ROLE(),
            governance.CURATOR_ROLE()
        ];
        address[5] memory holders = [admin, owner, curator, allocator, guardian];
        uint64[5] memory roles = [
            governance.ADMIN_ROLE(),
            governance.OWNER_ROLE(),
            governance.CURATOR_ROLE(),
            governance.ALLOCATOR_ROLE(),
            governance.GUARDIAN_ROLE()
        ];
        for (uint256 s = 0; s < selectors.length; s++) {
            assertEq(governance.getTargetFunctionRole(address(keeper), selectors[s]), expected[s], "keeper entry role");
            for (uint256 r = 0; r < holders.length; r++) {
                (bool immediate,) = governance.canCall(holders[r], address(keeper), selectors[s]);
                assertEq(immediate, roles[r] == expected[s], "exactly the mapped role reaches the keeper entry");
            }
        }

        bytes4[9] memory unmapped = [
            VifiKeeper.realizeForLoss.selector,
            VifiKeeper.markYield.selector,
            VifiKeeper.enforceTermination.selector,
            VifiKeeper.declareTermination.selector,
            VifiKeeper.addLiquidity.selector,
            VifiKeeper.requestRemoveLiquidity.selector,
            VifiKeeper.removeLiquidity.selector,
            VifiKeeper.claimBook.selector,
            VifiKeeper.sweepssAMM.selector
        ];
        for (uint256 i = 0; i < unmapped.length; i++) {
            assertEq(
                governance.getTargetFunctionRole(address(keeper), unmapped[i]),
                governance.ADMIN_ROLE(),
                "ungated keeper entries stay unmapped"
            );
        }

        for (uint256 r = 0; r < roles.length; r++) {
            (bool isMember,) = governance.hasRole(roles[r], address(keeper));
            assertFalse(isMember, "the keeper holds no role");
        }
    }

    /// @dev Per canon's G-50 and D-I: the fees are the Owner's and the epoch timing the
    /// Curator's. This is the Owner's only door in the protocol.
    function test_roleMatrix_theVaultFeesAreTheOwnersAndItsTimingTheCurators() public view {
        assertEq(
            governance.getTargetFunctionRole(address(vault), VifiUSDC.setFees.selector),
            governance.OWNER_ROLE(),
            "setFees is the Owner's"
        );
        assertEq(
            governance.getTargetFunctionRole(address(vault), VifiUSDC.setEpochTiming.selector),
            governance.CURATOR_ROLE(),
            "setEpochTiming is the Curator's"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The gate, exercised                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The refusal names the caller AND the door, unlike the bare `NotDeployer` it replaces.
    /// With eleven doors behind one gate, "you are not authorized" without the selector cannot
    /// distinguish a wrong signer from a selector the role table never mapped -- the two
    /// misconfigurations a fresh deployment is most likely to carry.
    function test_gate_refusesAnUnappointedCaller() public {
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, stranger, MetaVifi.setFactory.selector)
        );
        metaVifi.setFactory(makeAddr("factory"));
    }

    /// @dev The Allocator holds the deploy surface and nothing else. It is refused at an Admin
    /// door by the same gate that admits it at its own, which is the whole of role separation.
    function test_gate_refusesTheAllocatorAtAnAdminDoor() public {
        vm.prank(allocator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, allocator, MetaVifi.setFactory.selector)
        );
        metaVifi.setFactory(makeAddr("factory"));
    }

    /// @dev And the Curator is refused at an Admin door too, despite outranking the Allocator
    /// everywhere else. Canon's Curator runs parameters and admissions; the one-shot pointer
    /// bindings are STRUCTURE and the Admin's, because binding the factory is the power to register
    /// currencies against the float and binding the strategy is the power to move it.
    function test_gate_refusesTheCuratorAtAnAdminDoor() public {
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.setVault.selector)
        );
        metaVifi.setVault(makeAddr("strategy"));
    }

    /// @dev THE OWNER HAS NO DOOR ON THE CORE AT ALL. Its whole power is appointing and revoking
    /// the Curator and the Allocator, so even the structural pointer doors refuse it -- those are
    /// the Admin's.
    function test_gate_refusesTheOwnerAtAnAdminDoor() public {
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, owner, MetaVifi.setFactory.selector)
        );
        metaVifi.setFactory(makeAddr("factory"));
    }

    /// @dev THE OWNER IS REFUSED AT A CURATOR DOOR (D81). `AccessManager.hasRole` is plain
    /// membership with no admin fallthrough, so administering a role is the power to APPOINT it,
    /// not the power to ACT as it.
    /// @dev AND THE FOLLOWING LINES PROVE IT IS NOT A LOCKOUT. The Owner administers the Curator
    /// role, so it reaches the door by granting itself that role -- a transaction, an event, and
    /// an on-chain state a monitor can alert on -- instead of holding a silent super-user path.
    /// Under a live role grant delay that self-appointment also waits the delay.
    function test_gate_refusesTheOwnerAtACuratorDoorUntilItAppointsItself() public {
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, owner, MetaVifi.listAdapter.selector)
        );
        metaVifi.listAdapter(
            makeAddr("adapter"),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );

        address listed = _testAdapter();
        vm.startPrank(owner);
        governance.grantRole(governance.CURATOR_ROLE(), owner, 0);
        metaVifi.listAdapter(
            listed,
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        vm.stopPrank();

        assertEq(metaVifi.adapters(0), listed, "the Owner appointed itself, then acted");
    }

    /// @dev The happy path each refusal above protects, plus the clause that survived the move
    /// off `onlyDeployer`: the Admin binds once and cannot rebind. That is the rule that the pointer
    /// stays once-only in the CORE, so not even the Admin may rotate a bound pointer, whatever it
    /// can do to the role table.
    function test_gate_admitsTheAdminAndKeepsTheOneShotClause() public {
        address bound = makeAddr("factoryPointer");

        vm.prank(admin);
        metaVifi.setFactory(bound);
        assertEq(metaVifi.factory(), bound, "the Admin bound the factory");

        vm.prank(admin);
        vm.expectRevert(Errors.Core__FactoryAlreadySet.selector);
        metaVifi.setFactory(makeAddr("otherFactory"));
    }

    /// @dev A CURATOR-ONLY PRINCIPAL IS REFUSED AT THE FIVE ROUTINE ALLOCATOR DOORS, BY THE ROLE GATE.
    /// The constructor does not make the Curator an Allocator, so none of them opens to it. Driven
    /// as real calls against an unregistered id: `notTerminated` and `whenNotPaused` both pass for
    /// an id the registry does not hold, so the refusal each call meets is `onlyGovernance`'s own,
    /// named with the door it was refused at -- not a downstream arithmetic error that would pass
    /// whether or not the gate existed. The depth pair is refused at `VifiKeeper`, where its Allocator
    /// gate now sits (D112). The sixth Allocator door, the defend, is the test below.
    function test_gate_refusesACuratorOnlyPrincipalAtTheFiveRoutineAllocatorDoors() public {
        bytes32 id = keccak256("NGN");
        vm.startPrank(curator);

        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.pushToHub.selector)
        );
        metaVifi.pushToHub(id, 1);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.pullFromHub.selector)
        );
        metaVifi.pullFromHub(id, 1);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, curator, VifiKeeper.addDepth.selector)
        );
        keeper.addDepth(id, 1, 1, type(uint160).max);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, curator, VifiKeeper.removeDepth.selector)
        );
        keeper.removeDepth(id, 1);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, IAYCRegistry.deployIdle.selector)
        );
        metaVifi.deployIdle(address(0), 1);

        vm.stopPrank();
    }

    /// @dev THE DEFEND DOOR IS THE EXCEPTION: CANON'S `onlyAllocatorWithinCapOrCurator` ADMITS THE
    /// CURATOR AND THE ALLOCATOR, AND NOBODY ELSE. Driven against an unregistered id so no funded
    /// protocol is needed: a caller the gate admits goes on to meet `Core__UnknownCurrency`, while a
    /// caller it refuses meets `Core__NotAuthorized` naming the door. The Curator's branch and the
    /// Allocator's resolve the entry at different points -- the body for one, the budget for the
    /// other -- and both must still answer `Core__UnknownCurrency` rather than something about a cap.
    /// The uncapped spend itself is driven for real in `Headroom.t.sol`.
    function test_gate_theDefendDoorAdmitsTheCuratorAndTheAllocatorOnly() public {
        bytes32 id = keccak256("NGN");
        bytes4 door = MetaVifi.deployHubToHeadroom.selector;

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        metaVifi.deployHubToHeadroom(id, 1);

        vm.prank(allocator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        metaVifi.deployHubToHeadroom(id, 1);

        address[4] memory refused = [admin, owner, guardian, stranger];
        for (uint256 i = 0; i < refused.length; i++) {
            vm.prank(refused[i]);
            vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, refused[i], door));
            metaVifi.deployHubToHeadroom(id, 1);
        }
    }

    /// @dev AND A PRINCIPAL THE OWNER APPOINTS TO BOTH ROLES PASSES ALL SIX THROUGH THE TABLE.
    /// `AccessManager` lets one principal hold several roles and nothing here prevents it. Canon's
    /// defend escalation does not need it -- every Curator has that at the defend door -- so what the
    /// appointment adds is the other five doors. Asserted through `canCall`, the predicate the gate
    /// reads, because the doors' bodies need a funded protocol; at the defend door such a principal
    /// takes the Curator branch, driven for real in `Headroom.t.sol`.
    function test_gate_admitsADualAppointedPrincipalAtEveryAllocatorDoor() public {
        uint64 allocatorRole = governance.ALLOCATOR_ROLE();
        vm.prank(owner);
        governance.grantRole(allocatorRole, curator, 0);

        bytes4[4] memory doors = [
            MetaVifi.pushToHub.selector,
            MetaVifi.pullFromHub.selector,
            IAYCRegistry.deployIdle.selector,
            MetaVifi.deployHubToHeadroom.selector
        ];
        for (uint256 i = 0; i < doors.length; i++) {
            (bool immediate,) = governance.canCall(curator, address(metaVifi), doors[i]);
            assertTrue(immediate, "the dual-appointed principal passes the Allocator door");
        }
        // The depth pair's Allocator gate is on the keeper (D112).
        bytes4[2] memory depthDoors = [VifiKeeper.addDepth.selector, VifiKeeper.removeDepth.selector];
        for (uint256 i = 0; i < depthDoors.length; i++) {
            (bool immediate,) = governance.canCall(curator, address(keeper), depthDoors[i]);
            assertTrue(immediate, "and the keeper's depth doors");
        }
        assertTrue(governance.isCurator(curator), "and is still the Curator the defend gate asks first");
    }

    /// @dev Canon puts the adapter admission with the Curator (`vificore:1595`, `listAdapter`):
    /// it is a listing decision, not a custody pointer.
    function test_gate_admitsTheCuratorAtTheAdapterDoor() public {
        address adapter = _testAdapter();
        vm.prank(curator);
        metaVifi.listAdapter(
            adapter,
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        assertEq(metaVifi.adapters(0), adapter, "the Curator listed the adapter");
    }

    /// @dev Canon's admission, refused by the factory's own keeper check. The Curator and the
    /// Admin are refused there too: the Curator's gate is on `VifiKeeper.createCurrency`.
    function test_gate_refusesAnUnappointedCallerAtTheFactoryAdmission() public {
        ViFiFactory.CurrencyParams memory p;
        vm.prank(stranger);
        vm.expectRevert(Errors.Factory__NotKeeper.selector);
        factory.createCurrency(p);
    }

    /// @dev The caller gate outranks every parameter refusal below it in `createCurrency`: an
    /// unappointed caller handing in a deliberately invalid amplification still learns about the
    /// role, not the parameter. That ordering is canon's -- who is asking comes before what they
    /// asked for -- and an empty `CurrencyParams` is exactly the input that would otherwise trip
    /// `Factory__AmplificationOutOfRange` first.
    function test_gate_answersAuthorityBeforeParameterValidity() public {
        ViFiFactory.CurrencyParams memory p; // ssammA == 0, which `createCurrency` refuses
        vm.prank(stranger);
        vm.expectRevert(Errors.Factory__NotKeeper.selector);
        factory.createCurrency(p);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The keeper binding                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The twelve keeper doors admit the bound keeper and nobody else, every appointed role
    /// included (D112, D115). Driven against an unregistered id: `notTerminated` and `whenNotPaused`
    /// both pass for it, so the refusal each call meets is the keeper gate's own.
    function test_keeperDoors_refuseEveryCallerButTheBoundKeeper() public {
        bytes32 id = keccak256("NGN");
        address[6] memory callers = [admin, owner, curator, allocator, guardian, stranger];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.startPrank(callers[i]);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.addDepth(id, 1);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.removeDepth(id, 1);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.realizeForLoss();
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.markYield();
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            IWriteDownDoor(address(metaVifi)).writeDown(address(1), 0, bytes32(0));
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.declareTermination(id);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.enforceTermination(id);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.addLiquidity(id, callers[i], 1, 1, 0);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.requestRemoveLiquidity(id, callers[i], 1);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.removeLiquidity(id, callers[i], 0, 0);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.claimBook(id, callers[i]);
            vm.expectRevert(Errors.Core__NotKeeper.selector);
            metaVifi.sweepssAMM(id);
            vm.stopPrank();
        }
    }

    /// @dev THE ADMIN CANNOT VETO THE KEEPER DOORS (D112). Canon makes forced realization
    /// "mandatory and unvetoable" (`core-maths.md:429`). The Admin closes both targets and remaps
    /// the eleven core selectors, and every keeper entry still reaches the core: each call below
    /// meets the core's own answer past the gate, not `Core__NotAuthorized` or `Core__NotKeeper`.
    function test_keeperDoors_noAdminLeverBlocksTheKeeper() public {
        bytes32 id = keccak256("NGN");
        bytes4[11] memory doors = [
            MetaVifi.addDepth.selector,
            MetaVifi.removeDepth.selector,
            MetaVifi.realizeForLoss.selector,
            MetaVifi.markYield.selector,
            MetaVifi.declareTermination.selector,
            MetaVifi.enforceTermination.selector,
            MetaVifi.addLiquidity.selector,
            MetaVifi.requestRemoveLiquidity.selector,
            MetaVifi.removeLiquidity.selector,
            MetaVifi.claimBook.selector,
            MetaVifi.sweepssAMM.selector
        ];
        bytes4[] memory remapped = new bytes4[](doors.length);
        for (uint256 i = 0; i < doors.length; i++) {
            remapped[i] = doors[i];
        }

        vm.startPrank(admin);
        governance.setTargetFunctionRole(address(metaVifi), remapped, governance.GUARDIAN_ROLE());
        governance.setTargetClosed(address(metaVifi), true);
        governance.setTargetClosed(address(keeper), true);
        vm.stopPrank();

        vm.startPrank(stranger);
        assertEq(keeper.markYield(), 0, "the mark still runs");
        vm.expectPartialRevert(Errors.Core__ForcedRealizationNotRequired.selector);
        keeper.realizeForLoss();
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        keeper.enforceTermination(id);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        keeper.requestRemoveLiquidity(id, 1);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        keeper.removeLiquidity(id, 0, 0);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        keeper.claimBook(id);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        keeper.sweepssAMM(id);
        vm.stopPrank();

        vm.prank(curator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotCosigned.selector, id));
        keeper.declareTermination(id);

        uint64[5] memory roles = [
            governance.ADMIN_ROLE(),
            governance.OWNER_ROLE(),
            governance.CURATOR_ROLE(),
            governance.ALLOCATOR_ROLE(),
            governance.GUARDIAN_ROLE()
        ];
        for (uint256 r = 0; r < roles.length; r++) {
            (bool isMember,) = governance.hasRole(roles[r], address(keeper));
            assertFalse(isMember, "there is no role the Admin could revoke from the keeper");
        }
    }

    /// @dev AND THE ADMIN CANNOT OPEN THEM TO ANOTHER ADDRESS (D112). The table admits the Admin at
    /// an unmapped selector, and the core still refuses it; the governance door without the
    /// Curator is refused on both layers.
    function test_keeperDoors_noAdminLeverOpensThemToAnotherAddress() public {
        bytes32 id = keccak256("NGN");
        (bool tablePasses,) = governance.canCall(admin, address(metaVifi), MetaVifi.declareTermination.selector);
        assertTrue(tablePasses, "the table would admit the Admin");

        vm.startPrank(admin);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        metaVifi.declareTermination(id);
        vm.expectRevert(abi.encodeWithSelector(Errors.Keeper__NotCurator.selector, admin));
        keeper.declareTermination(id);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        IWriteDownDoor(address(metaVifi)).writeDown(address(1), 0, bytes32(0));
        vm.expectRevert(abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, admin, WRITE_DOWN));
        IWriteDownDoor(address(keeper)).writeDown(address(1), 0, bytes32(0));
        vm.stopPrank();
    }

    /// @dev `setKeeper` is one-shot: the Admin itself cannot re-point a bound keeper.
    function test_setKeeper_refusesToRepointABoundKeeper() public {
        vm.prank(admin);
        vm.expectRevert(Errors.Core__KeeperAlreadySet.selector);
        metaVifi.setKeeper(makeAddr("otherKeeper"));
        assertEq(metaVifi.keeper(), address(keeper), "the keeper did not move");
    }

    function test_setKeeper_refusesZero() public {
        MetaVifi unbound = _unboundCore();
        vm.prank(admin);
        vm.expectRevert(Errors.Core__ZeroKeeper.selector);
        unbound.setKeeper(address(0));
    }

    /// @dev Admin-gated like the other pointer doors: the Curator is refused.
    function test_setKeeper_refusesANonAdmin() public {
        MetaVifi unbound = _unboundCore();
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.setKeeper.selector)
        );
        unbound.setKeeper(address(keeper));
    }

    /// @dev Unbound, the twelve doors admit nobody: the zero keeper matches no caller.
    function test_setKeeper_bindsOnceAndUnboundAdmitsNobody() public {
        MetaVifi unbound = _unboundCore();
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        unbound.markYield();

        vm.prank(admin);
        unbound.setKeeper(address(keeper));
        assertEq(unbound.keeper(), address(keeper), "keeper pointer bound");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Rotation                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The old holder loses every power in the same transaction as the revoke. Nothing in
    /// the core caches an appointment, because the core holds a pointer at the role STORE and
    /// never at a role HOLDER -- which is the property the predicate veneer exists to preserve.
    function test_rotation_stripsTheOldHolderImmediately() public {
        address newCurator = makeAddr("newCurator");
        uint64 curatorRole = governance.CURATOR_ROLE();

        vm.startPrank(owner);
        governance.grantRole(curatorRole, newCurator, 0);
        governance.revokeRole(curatorRole, curator);
        vm.stopPrank();

        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, curator, MetaVifi.listAdapter.selector)
        );
        metaVifi.listAdapter(
            makeAddr("adapter"),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );

        address listed = _testAdapter();
        vm.prank(newCurator);
        metaVifi.listAdapter(
            listed,
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        assertEq(metaVifi.adapters(0), listed, "the new Curator holds the door");
    }

    /// @dev Fuzzed over the rotation target, because the property is about the STORE and not
    /// about any particular address: whoever holds the role reaches the door and whoever does
    /// not is refused, for every address that is not already appointed.
    function test_fuzz_rotation_movesAuthorityWholesale(address newCurator) public {
        vm.assume(newCurator != curator && newCurator != owner && newCurator != admin && newCurator != address(0));
        vm.assume(newCurator != allocator && newCurator != guardian);
        uint64 curatorRole = governance.CURATOR_ROLE();

        vm.startPrank(owner);
        governance.grantRole(curatorRole, newCurator, 0);
        governance.revokeRole(curatorRole, curator);
        vm.stopPrank();

        assertTrue(governance.isCurator(newCurator), "authority moved");
        assertFalse(governance.isCurator(curator), "and did not stay");

        (bool oldStillPasses,) = governance.canCall(curator, address(metaVifi), MetaVifi.listAdapter.selector);
        assertFalse(oldStillPasses, "the old Curator reaches nothing");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        The binders                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The binder runs once. That is ALL it freezes: the Admin can still remap what it wrote
    /// through `setTargetFunctionRole` (pinned in `Governance.t.sol`), so this is a guard against
    /// a re-run clobbering the table, not a seal on the table.
    function test_bindMetaVifi_refusesASecondBind() public {
        vm.prank(admin);
        vm.expectRevert(Errors.Governance__AlreadyBound.selector);
        governance.bindMetaVifi(address(metaVifi));
    }

    function test_bindVault_refusesASecondBind() public {
        vm.prank(admin);
        vm.expectRevert(Errors.Governance__AlreadyBound.selector);
        governance.bindVault(address(vault));
    }

    /// @dev The Owner holds the vault's fee door but not the binder that writes it: binding is
    /// structure, which is the Admin's.
    function test_bindVault_refusesTheOwner() public {
        uint64 adminRole = governance.ADMIN_ROLE();
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, owner, adminRole)
        );
        governance.bindVault(address(vault));
    }

    /// @dev The Admin mistypes the vault address. The refusal leaves the one-shot bind unspent, so the real
    /// vault still takes its two rows.
    function test_bindVault_refusesATargetWithNoCode() public {
        VifiGovernance fresh = _deployGovernance(admin);
        address notAContract = makeAddr("notAContract");

        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(Errors.Governance__TargetHasNoCode.selector, notAContract));
        fresh.bindVault(notAContract);

        vm.prank(admin);
        fresh.bindVault(address(vault));
        assertEq(fresh.getTargetFunctionRole(address(vault), VifiUSDC.setFees.selector), fresh.OWNER_ROLE(), "fees row");
        assertEq(
            fresh.getTargetFunctionRole(address(vault), VifiUSDC.setEpochTiming.selector),
            fresh.CURATOR_ROLE(),
            "timing row"
        );
    }

    function test_bindKeeper_refusesASecondBind() public {
        vm.prank(admin);
        vm.expectRevert(Errors.Governance__AlreadyBound.selector);
        governance.bindKeeper(address(keeper));
    }

    function test_bindKeeper_refusesATargetWithNoCode() public {
        VifiGovernance fresh = _deployGovernance(admin);
        address notAContract = makeAddr("notAContract");

        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(Errors.Governance__TargetHasNoCode.selector, notAContract));
        fresh.bindKeeper(notAContract);
    }

    function test_bindKeeper_refusesTheOwner() public {
        uint64 adminRole = governance.ADMIN_ROLE();
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessManager.AccessManagerUnauthorizedAccount.selector, owner, adminRole)
        );
        governance.bindKeeper(address(keeper));
    }

    /// @dev A target with no code is an operator typo that would otherwise produce a governance
    /// layer wired to nothing, with every real selector silently left at the ADMIN default and
    /// the run-once flag already spent.
    function test_bindMetaVifi_refusesATargetWithNoCode() public {
        VifiGovernance fresh = _deployGovernance(admin);
        address notAContract = makeAddr("notAContract");

        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(Errors.Governance__TargetHasNoCode.selector, notAContract));
        fresh.bindMetaVifi(notAContract);
    }

    /// @dev D70, from the Admin's side. The Admin holds `updateAuthority`, the one lever that could
    /// repoint a contract's whole governance layer -- and against the core it does nothing, because
    /// `MetaVifi` is not `AccessManaged` and has no `setAuthority` to call. The authority the core
    /// answers to is an immutable, and this is the test that it stays one.
    function test_updateAuthority_isInertAgainstTheCore() public {
        address elsewhere = makeAddr("elsewhere");
        vm.prank(admin);
        // The core has no setAuthority and no fallback, so the call fails with empty revert data
        vm.expectRevert();
        governance.updateAuthority(address(metaVifi), elsewhere);

        assertEq(metaVifi.governance(), address(governance), "the core's authority did not move");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The core's pointer                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `i_governance` is immutable and there is no `setAuthority` (D70), so a codeless
    /// address would brick the whole privileged surface with no way back. Nothing downstream
    /// refuses it: `canCall` on an EOA returns empty returndata rather than reverting cleanly.
    function test_constructor_refusesAGovernanceWithNoCode() public {
        address notAContract = makeAddr("notAContract");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__GovernanceHasNoCode.selector, notAContract));
        new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            RR_MAX,
            notAContract,
            PAUSE_MAX,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            _terminationParams(),
            address(this)
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Fixtures                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A second core on the same governance, with nothing bound. Its selectors are unmapped,
    /// so they sit at the `ADMIN_ROLE` default.
    function _unboundCore() internal returns (MetaVifi) {
        return MetaVifi(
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
    }

    /// @dev Canon's gated surface on the core, in the spec's own table order. A hand-kept mirror
    /// of `VifiGovernance.bindMetaVifi`, deliberately -- see the matrix's docblock.
    function _gatedSelectors() internal pure returns (bytes4[19] memory) {
        return [
            MetaVifi.setVault.selector,
            MetaVifi.setFactory.selector,
            MetaVifi.setKeeper.selector,
            MetaVifi.listAdapter.selector,
            MetaVifi.delistAdapter.selector,
            MetaVifi.stepAdapterCap.selector,
            MetaVifi.pushToHub.selector,
            MetaVifi.pullFromHub.selector,
            IAYCRegistry.deployIdle.selector,
            MetaVifi.deployHubToHeadroom.selector,
            MetaVifi.pause.selector,
            MetaVifi.cosignTermination.selector,
            MetaVifi.setOtcPrices.selector,
            MetaVifi.setOtcFloors.selector,
            MetaVifi.setThetaMin.selector,
            MetaVifi.collectManagerFee.selector,
            FORCE_DELIST,
            RECOVER_RETIRED,
            MetaVifi.setAlphaBps.selector
        ];
    }

    /// @dev The compiled ABI's state-changing externals, read over FFI. `ffi = true` is already
    /// set for the differential-oracle layer (AGENTS 13), and `tooling/` already holds a
    /// python check the build gates run, so neither the cheatcode nor the interpreter is a new
    /// dependency here.
    /// @dev IT READS THE ARTIFACT, WHICH MEANS IT READS WHAT WAS ACTUALLY COMPILED. A signature
    /// list maintained in Solidity describes what its author believed the contract had; this
    /// describes what `forge build` produced a moment ago.
    function _stateChangingExternals() internal returns (string[] memory) {
        string[] memory cmd = new string[](3);
        cmd[0] = "python3";
        cmd[1] = "tooling/state_changing_abi.py";
        cmd[2] = "out/MetaVifi.sol/MetaVifi.json";
        return vm.split(string(vm.ffi(cmd)), ";");
    }

    /// @dev Canon's permissionless and pointer-gated doors: the set that is ungated ON PURPOSE.
    /// @dev THE CLAIMS ARE UNGATED BECAUSE THEY ARE THE HOLDER'S OWN MONEY. `claimFiat` burns the
    /// caller's fiat and pays the caller; a role gate would be a role holder standing between a
    /// settled claim and the person it already belongs to. Canon holds the claims "static awaiting
    /// collection" with no deadline and no re-pricing, which is the same statement from the other
    /// side. Its precondition is a lifecycle one, `whenTerminated`, and lifecycle is not identity.
    /// @dev THE TEN KEEPER DOORS ARE IN THIS SET BECAUSE THE TABLE DOES NOT GATE THEM (D112-D115).
    /// Each reads or moves a pool, so the core admits them from the bound keeper alone, by
    /// address. The rule door, `realizeForLoss` and `markYield` stay permissionless on
    /// `VifiKeeper`, which opens a fresh lock for each; the Curator's half of the governance door
    /// and the Allocator's gate on the depth pair are checked there too. The four Guarantor doors
    /// are permissionless on `VifiKeeper`, which names its caller as the owner, and so is the sweep.
    /// `syncTheta` admits only the currency's own ssAMM hook, by address.
    function _isDeliberatelyUngated(bytes4 selector) internal pure returns (bool) {
        return selector == MetaVifi.expansion.selector || selector == MetaVifi.contraction.selector
            || selector == MetaVifi.putFloat.selector || selector == MetaVifi.drawFloat.selector
            || selector == MetaVifi.registerCurrency.selector || selector == MetaVifi.convertExcessHeadroom.selector
            || selector == MetaVifi.claimFiat.selector || selector == MetaVifi.claimRent.selector
            || selector == MetaVifi.addDepth.selector || selector == MetaVifi.removeDepth.selector
            || selector == MetaVifi.declareTermination.selector || selector == MetaVifi.enforceTermination.selector
            || selector == MetaVifi.realizeForLoss.selector || selector == MetaVifi.markYield.selector
            || selector == MetaVifi.addLiquidity.selector || selector == MetaVifi.requestRemoveLiquidity.selector
            || selector == MetaVifi.removeLiquidity.selector || selector == MetaVifi.claimBook.selector
            || selector == MetaVifi.sweepssAMM.selector || selector == MetaVifi.accrueManagerFee.selector
            || selector == MetaVifi.reserveFloat.selector || selector == MetaVifi.releaseFloat.selector
            || selector == MetaVifi.syncTheta.selector || selector == WRITE_DOWN
            // The upgrade door checks the immutable upgrader itself, and initialize is spent inside the
            // proxy's construction. None is in the role table: test/CoreUpgrade.t.sol proves each gate.
            || selector == MetaVifi.initialize.selector || selector == MetaVifi.upgradeToAndCall.selector;
    }

    function _isGated(bytes4 selector) internal pure returns (bool) {
        bytes4[19] memory gated = _gatedSelectors();
        for (uint256 i = 0; i < gated.length; i++) {
            if (gated[i] == selector) return true;
        }
        return false;
    }

    /// @dev The three pointer doors map to `ADMIN_ROLE`: structural wiring, not appointment.
    function _expectedRoles() internal view returns (uint64[19] memory) {
        uint64 ad = governance.ADMIN_ROLE();
        uint64 c = governance.CURATOR_ROLE();
        uint64 a = governance.ALLOCATOR_ROLE();
        uint64 g = governance.GUARDIAN_ROLE();
        uint64 o = governance.OWNER_ROLE();
        return [ad, ad, ad, c, c, c, a, a, a, a, g, g, a, c, c, o, c, c, c];
    }

    function _testAdapter() internal returns (address) {
        return address(new BaseAYCAdapterHarness(address(metaVifi), Addresses.USDC));
    }
}
