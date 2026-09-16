// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice The gates `VifiGovernance` opens on a real core and factory: which role reaches which
/// selector, what an unauthorized caller is told, and the ordering that decides WHICH refusal a
/// caller meets when more than one applies. `test/Governance.t.sol` covers the governance
/// contract on its own; nothing here re-tests that.
/// @dev THIS IS THE ONE SUITE THAT HOLDS FOUR DISTINCT ROLE HOLDERS. Every other suite runs
/// through `ForkFixture._deployGovernedCore`, which appoints the test contract to all four roles
/// so that a test about the impairment waterfall does not acquire an opinion about role
/// separation. The separation itself is asserted only here.
contract GovernanceGatesTest is ForkFixture {
    MetaVifi internal metaVifi;
    ViFiFactory internal factory;

    address internal owner = makeAddr("owner");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();

        governance = new VifiGovernance(
            VifiGovernance.Appointment({owner: owner, curator: curator, allocator: allocator, guardian: guardian}),
            VifiGovernance.Delays({curator: 0, allocator: 0, guardian: 0, owner: 0, grant: 0}),
            1 days,
            5 days
        );
        metaVifi = new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            Addresses.POSITION_MANAGER,
            RR_MAX,
            address(governance),
            PAUSE_MAX,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS
        );
        factory = new ViFiFactory(metaVifi, MAX_GAMMA);

        vm.startPrank(owner);
        governance.bindMetaVifi(address(metaVifi));
        governance.bindFactory(address(factory));
        vm.stopPrank();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The role matrix, generated                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev #39's acceptance criterion: every gated external against every role, asserting that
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
        bytes4[12] memory selectors = _gatedSelectors();
        uint64[12] memory expected = _expectedRoles();
        address[4] memory holders = [owner, curator, allocator, guardian];
        uint64[4] memory roles = [
            governance.OWNER_ROLE(), governance.CURATOR_ROLE(), governance.ALLOCATOR_ROLE(), governance.GUARDIAN_ROLE()
        ];

        for (uint256 s = 0; s < selectors.length; s++) {
            assertEq(
                governance.getTargetFunctionRole(address(metaVifi), selectors[s]),
                expected[s],
                "selector maps to its canon role"
            );

            for (uint256 r = 0; r < holders.length; r++) {
                (bool immediate,) = governance.canCall(holders[r], address(metaVifi), selectors[s]);

                // Two ways a holder legitimately passes, and no third.
                //  - it holds the mapped role;
                //  - it is the Curator at an Allocator door, which is `deployHubToHeadroom`'s
                //    non-uniform gate: the Curator holds ALLOCATOR_ROLE by construction and the
                //    core skips its state-relative cap for it.
                //
                // THE OWNER IS NOT A THIRD WAY (D81), AND THAT SURPRISED THIS TEST BEFORE IT
                // PINNED IT. `AccessManager.hasRole` reads plain membership with no admin
                // fallthrough (`AccessManager.sol`, `hasRole` -> `getAccess`), so holding
                // `ADMIN_ROLE` does NOT admit the Owner at a Curator-mapped or Allocator-mapped
                // door. It is CONFORMANCE rather than a quirk we tolerate: canon's own Owner row
                // reads "the root of the appointment tree; holds no operational power", which is
                // exactly what no-fallthrough produces. The Owner still gets there by granting
                // itself the role -- a transaction, an event and a state a monitor can alert on,
                // rather than a silent super-user path through every gate in the protocol.
                bool shouldPass = roles[r] == expected[s]
                    || (expected[s] == governance.ALLOCATOR_ROLE() && roles[r] == governance.CURATOR_ROLE());
                assertEq(immediate, shouldPass, "exactly the admitted roles pass");
            }

            (bool strangerPasses,) = governance.canCall(stranger, address(metaVifi), selectors[s]);
            assertFalse(strangerPasses, "no unappointed address reaches a gated selector");
        }
    }

    /// @dev THE HALF THAT ACTUALLY CATCHES A NEW DOOR, and the half a hand-kept array cannot
    /// be: the list of state-changing externals is read OFF THE COMPILED ABI over FFI, not
    /// written down here. Adding an external to `MetaVifi` therefore fails this test until the
    /// new door is either mapped to a role or named below as deliberately ungated. That is #39's
    /// acceptance criterion in as many words -- "a new ungated external should fail this test by
    /// construction" -- and it is the one property the matrix above cannot supply, because a
    /// selector nobody added to `_gatedSelectors` is simply never iterated.
    /// @dev VIEWS ARE FILTERED OUT BY THE SCRIPT, not by this test. They carry no authority, so
    /// a new one is not a governance change and must not fail a governance test.
    /// @dev THE UNGATED SET IS CANON'S, NOT A CONVENIENCE. `markYield`, `realizeForLoss` and
    /// `convertExcessHeadroom` are keeper mechanics -- "mechanical, a cap not a judgment"
    /// (`core-maths.md:419`). `terminate` is the collateral door, "mandatory and unvetoable"
    /// (`:429`), and carries its governance arm's guard internally rather than in the role table.
    /// `expansion`/`contraction`, the float pair and `registerCurrency` carry POINTER gates
    /// (`onlyRouter`, `onlyFloatStrategy`, `onlyFactory`), which are bindings rather than roles.
    function test_roleMatrix_everyStateChangingExternalIsClassified() public {
        string[] memory signatures = _stateChangingExternals();
        assertGt(signatures.length, 0, "the ABI read produced something");

        uint64 admin = governance.ADMIN_ROLE();
        uint256 gatedSeen;

        for (uint256 i = 0; i < signatures.length; i++) {
            bytes4 selector = bytes4(keccak256(bytes(signatures[i])));
            uint64 role = governance.getTargetFunctionRole(address(metaVifi), selector);

            if (_isDeliberatelyUngated(selector)) {
                // An ungated door must ALSO be unmapped, or the two statements disagree and a
                // reader cannot tell which one the protocol enforces.
                assertEq(role, admin, string.concat("ungated but mapped: ", signatures[i]));
                continue;
            }

            // Everything else must appear in the gated table, which is what makes a NEW external
            // fail: it is neither ungated nor listed, so this is the line it lands on.
            assertTrue(_isGated(selector), string.concat("unclassified external: ", signatures[i]));
            gatedSeen++;
        }

        assertEq(gatedSeen, _gatedSelectors().length, "every gated selector was reached from the ABI");
    }

    /// @dev Canon's admission sits on the factory, not the core, and takes a role table of its
    /// own -- `bindFactory` writes it, and a deployment may bind one target without the other.
    function test_roleMatrix_theFactoryAdmissionIsTheCurators() public view {
        assertEq(
            governance.getTargetFunctionRole(address(factory), ViFiFactory.createCurrency.selector),
            governance.CURATOR_ROLE(),
            "createCurrency is canon's Curator admission"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The gate, exercised                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The refusal names the caller AND the door, unlike the bare `NotDeployer` it replaces.
    /// With ten doors behind one gate, "you are not authorized" without the selector cannot
    /// distinguish a wrong signer from a selector the role table never mapped -- the two
    /// misconfigurations a fresh deployment is most likely to carry.
    function test_gate_refusesAnUnappointedCaller() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, stranger, MetaVifi.setFactory.selector));
        metaVifi.setFactory(makeAddr("factory"));
    }

    /// @dev The Allocator holds the deploy surface and nothing else. It is refused at an Owner
    /// door by the same gate that admits it at its own, which is the whole of role separation.
    function test_gate_refusesTheAllocatorAtAnOwnerDoor() public {
        vm.prank(allocator);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, allocator, MetaVifi.setRouter.selector));
        metaVifi.setRouter(makeAddr("router"));
    }

    /// @dev And the Curator is refused at an Owner door too, despite outranking the Allocator
    /// everywhere else. Canon's Curator runs parameters and admissions; the write-once pointer
    /// bindings are the Owner's, because binding the router is the power to mint claims against
    /// escrow and binding the strategy is the power to move the float.
    function test_gate_refusesTheCuratorAtAnOwnerDoor() public {
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, curator, MetaVifi.setFloatStrategy.selector)
        );
        metaVifi.setFloatStrategy(makeAddr("strategy"));
    }

    /// @dev THE OWNER IS REFUSED AT A CURATOR DOOR (D81), which is the direction nobody expects
    /// and is worth a test of its own. `AccessManager.hasRole` is plain membership with no admin
    /// fallthrough, so `ADMIN_ROLE` is the power to APPOINT rather than the power to ACT.
    /// @dev IT IS CANON, NOT A CONCESSION TO THE LIBRARY. The governance spec's own Owner row
    /// reads "the root of the appointment tree; holds no operational power", so `AccessManager`'s
    /// behaviour puts this protocol IN conformance rather than out of it -- which is why D81
    /// records it as a verified fact rather than as a deviation.
    /// @dev AND THE FOLLOWING LINES PROVE IT IS NOT A LOCKOUT. The Owner reaches the door by
    /// granting itself the role -- a transaction, an event, and an on-chain state a monitor can
    /// alert on -- instead of holding a silent super-user path through every gate.
    function test_gate_refusesTheOwnerAtACuratorDoorUntilItAppointsItself() public {
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, owner, MetaVifi.setAdapter.selector));
        metaVifi.setAdapter(makeAddr("adapter"));

        address listed = makeAddr("adapterAfterSelfAppointment");
        vm.startPrank(owner);
        governance.grantRole(governance.CURATOR_ROLE(), owner, 0);
        metaVifi.setAdapter(listed);
        vm.stopPrank();

        assertEq(address(metaVifi.adapter()), listed, "the Owner appointed itself, then acted");
    }

    /// @dev The happy path each refusal above protects, plus the clause that survived the move
    /// off `onlyDeployer`: the Owner binds once and cannot rebind. That is #119 -- the gate got
    /// wider and the binding did not, so not even the Owner may rotate a bound pointer.
    function test_gate_admitsTheOwnerAndKeepsTheOneShotClause() public {
        address bound = makeAddr("factoryPointer");

        vm.prank(owner);
        metaVifi.setFactory(bound);
        assertEq(metaVifi.factory(), bound, "the Owner bound the factory");

        vm.prank(owner);
        vm.expectRevert(MetaVifi.FactoryAlreadySet.selector);
        metaVifi.setFactory(makeAddr("otherFactory"));
    }

    /// @dev Canon puts the adapter admission with the Curator (`vificore:1595`, `listAdapter`):
    /// it is a listing decision, not a custody pointer.
    function test_gate_admitsTheCuratorAtTheAdapterDoor() public {
        address adapter = makeAddr("adapter");
        vm.prank(curator);
        metaVifi.setAdapter(adapter);
        assertEq(address(metaVifi.adapter()), adapter, "the Curator listed the adapter");
    }

    /// @dev Canon's admission, refused on the factory's own table rather than the core's. The
    /// two errors are deliberately distinct types so a caller can tell a factory
    /// misconfiguration from a core one.
    function test_gate_refusesAnUnappointedCallerAtTheFactoryAdmission() public {
        ViFiFactory.CurrencyParams memory p;
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(ViFiFactory.NotAuthorized.selector, stranger, ViFiFactory.createCurrency.selector)
        );
        factory.createCurrency(p);
    }

    /// @dev The caller gate outranks every parameter refusal below it in `createCurrency`: an
    /// unappointed caller handing in a deliberately invalid amplification still learns about the
    /// role, not the parameter. That ordering is canon's -- who is asking comes before what they
    /// asked for -- and an empty `CurrencyParams` is exactly the input that would otherwise trip
    /// `AmplificationOutOfRange` first.
    function test_gate_answersAuthorityBeforeParameterValidity() public {
        ViFiFactory.CurrencyParams memory p; // ssammA == 0, which `createCurrency` refuses
        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(ViFiFactory.NotAuthorized.selector, stranger, ViFiFactory.createCurrency.selector)
        );
        factory.createCurrency(p);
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
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, curator, MetaVifi.setAdapter.selector));
        metaVifi.setAdapter(makeAddr("adapter"));

        address listed = makeAddr("adapter2");
        vm.prank(newCurator);
        metaVifi.setAdapter(listed);
        assertEq(address(metaVifi.adapter()), listed, "the new Curator holds the door");
    }

    /// @dev Fuzzed over the rotation target, because the property is about the STORE and not
    /// about any particular address: whoever holds the role reaches the door and whoever does
    /// not is refused, for every address that is not already appointed.
    function test_fuzz_rotation_movesAuthorityWholesale(address newCurator) public {
        vm.assume(newCurator != curator && newCurator != owner && newCurator != address(0));
        vm.assume(newCurator != allocator && newCurator != guardian);
        uint64 curatorRole = governance.CURATOR_ROLE();

        vm.startPrank(owner);
        governance.grantRole(curatorRole, newCurator, 0);
        governance.revokeRole(curatorRole, curator);
        vm.stopPrank();

        assertTrue(governance.isCurator(newCurator), "authority moved");
        assertFalse(governance.isCurator(curator), "and did not stay");

        (bool oldStillPasses,) = governance.canCall(curator, address(metaVifi), MetaVifi.setAdapter.selector);
        assertFalse(oldStillPasses, "the old Curator reaches nothing");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        The binders                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Write-once: re-mapping a selector is the one governance change no timelock covers,
    /// because it changes who the timelock applies to.
    function test_bindMetaVifi_refusesASecondBind() public {
        vm.prank(owner);
        vm.expectRevert(VifiGovernance.AlreadyBound.selector);
        governance.bindMetaVifi(address(metaVifi));
    }

    function test_bindFactory_refusesASecondBind() public {
        vm.prank(owner);
        vm.expectRevert(VifiGovernance.AlreadyBound.selector);
        governance.bindFactory(address(factory));
    }

    /// @dev A target with no code is an operator typo that would otherwise produce a governance
    /// layer wired to nothing, with every real selector silently left at the ADMIN default and
    /// the write-once flag already spent.
    function test_bindMetaVifi_refusesATargetWithNoCode() public {
        VifiGovernance fresh = _deployGovernance(owner);
        address notAContract = makeAddr("notAContract");

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(VifiGovernance.TargetHasNoCode.selector, notAContract));
        fresh.bindMetaVifi(notAContract);
    }

    /// @dev The selector table is the Owner's alone. A Curator that could re-map selectors would
    /// be able to appoint itself through every door in the protocol.
    function test_bindFactory_refusesAnyoneButTheOwner() public {
        VifiGovernance fresh = _deployGovernance(owner);
        vm.prank(curator);
        vm.expectRevert();
        fresh.bindFactory(address(factory));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The core's pointer                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `i_governance` is immutable and there is no `setAuthority` (D70), so a codeless
    /// address would brick the whole privileged surface with no way back. Nothing downstream
    /// refuses it: `canCall` on an EOA returns empty returndata rather than reverting cleanly.
    function test_constructor_refusesAGovernanceWithNoCode() public {
        address notAContract = makeAddr("notAContract");
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.GovernanceHasNoCode.selector, notAContract));
        new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            Addresses.POSITION_MANAGER,
            RR_MAX,
            notAContract,
            PAUSE_MAX,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS
        );
    }

    /// @dev The factory reads its authority off the core rather than taking one of its own, the
    /// same construction `poolManager` takes and for the same reason: the two cannot be pointed
    /// at different role tables.
    function test_factory_inheritsTheCoresGovernance() public view {
        assertEq(metaVifi.governance(), address(governance), "the core names its authority");
        assertEq(
            governance.getTargetFunctionRole(address(factory), ViFiFactory.createCurrency.selector),
            governance.CURATOR_ROLE(),
            "and the factory was bound on that same authority"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Fixtures                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's gated surface on the core, in the spec's own table order. A hand-kept mirror
    /// of `VifiGovernance.bindMetaVifi`, deliberately -- see the matrix's docblock.
    function _gatedSelectors() internal pure returns (bytes4[12] memory) {
        return [
            MetaVifi.setFloatStrategy.selector,
            MetaVifi.setFactory.selector,
            MetaVifi.setRouter.selector,
            MetaVifi.setAdapter.selector,
            MetaVifi.pushToHub.selector,
            MetaVifi.pullFromHub.selector,
            MetaVifi.addDepth.selector,
            MetaVifi.removeDepth.selector,
            MetaVifi.deployIdle.selector,
            MetaVifi.deployHubToHeadroom.selector,
            MetaVifi.pause.selector,
            MetaVifi.cosignTermination.selector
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
    function _isDeliberatelyUngated(bytes4 selector) internal pure returns (bool) {
        return selector == MetaVifi.expansion.selector || selector == MetaVifi.contraction.selector
            || selector == MetaVifi.putFloat.selector || selector == MetaVifi.drawFloat.selector
            || selector == MetaVifi.registerCurrency.selector || selector == MetaVifi.terminate.selector
            || selector == MetaVifi.realizeForLoss.selector || selector == MetaVifi.markYield.selector
            || selector == MetaVifi.convertExcessHeadroom.selector;
    }

    function _isGated(bytes4 selector) internal pure returns (bool) {
        bytes4[12] memory gated = _gatedSelectors();
        for (uint256 i = 0; i < gated.length; i++) {
            if (gated[i] == selector) return true;
        }
        return false;
    }

    function _expectedRoles() internal view returns (uint64[12] memory) {
        uint64 o = governance.OWNER_ROLE();
        uint64 c = governance.CURATOR_ROLE();
        uint64 a = governance.ALLOCATOR_ROLE();
        uint64 g = governance.GUARDIAN_ROLE();
        return [o, o, o, c, a, a, a, a, a, a, g, g];
    }
}
