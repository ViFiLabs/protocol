// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {Test} from "@forge-std/Test.sol";
import {VmSafe} from "@forge-std/Vm.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice Phase 1 as `DeployVifi` broadcasts it: `Deploy.genesis` on a Base Sepolia fork, signed by
/// an arbitrary key, handing all five roles to holders that are not that key.
/// @dev A wrapper exposes `Deploy.keeper`'s refusal to `expectRevert`: inside `Deploy.genesis` it
/// fires only after the earlier deploys, which the expectation would bind to instead.
contract KeeperDeployWrapper {
    function keeper(MetaVifi meta, ViFiFactory f) external returns (VifiKeeper) {
        return Deploy.keeper(meta, f);
    }
}

contract DeployGenesisTest is Test {
    /// @dev The core's `vault` in its storage layout
    bytes32 internal constant CORE_VAULT_SLOT = bytes32(uint256(3));

    address internal deployer = makeAddr("any deploy key");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");
    /// @dev Two stand-in contracts deployed in `setUp`. `Deploy.genesis` does not run `checkGovernanceCode`.
    address internal admin;
    address internal owner;

    MockUSDC internal usdc;
    Deploy.Genesis internal g;

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        admin = address(new MockUSDC());
        owner = address(new MockUSDC());
        usdc = new MockUSDC();

        Deploy.GenesisParams memory p = _params();
        vm.startPrank(deployer);
        g = Deploy.genesis(p, deployer);
        vm.stopPrank();
    }

    function _params() internal view returns (Deploy.GenesisParams memory p) {
        string memory config = vm.readFile("config.toml");
        p.usdc = address(usdc);
        p.rrMax = Deploy.resolveRrMax(config);
        p.appointment = VifiGovernance.Appointment({
            admin: admin, owner: owner, curator: curator, allocator: allocator, guardian: guardian
        });
        p.executionWindow = Deploy.resolveExecutionWindow(config);
        p.pauseMax = Deploy.resolvePauseMax(config);
        p.defendWindow = Deploy.resolveDefendWindow(config);
        p.defendCapBps = Deploy.resolveDefendCapBps(config);
        p.maxGamma = Deploy.resolveMaxGamma(config);
        p.termination = Deploy.resolveTermination(config);
        p.ramp = Deploy.resolveRamp(config);
        p.upgradeDelay = Deploy.resolveUpgradeDelay(config, block.chainid);
        (p.cooldown, p.epochLength) = Deploy.vaultEpochs(config);
        (p.entryBps, p.exitBps, p.mgmtBps, p.perfBps) = Deploy.vaultFees(config);
    }

    /// @dev The assertion that matters: a deploy that granted every Safe its role but forgot to
    /// stand down would leave one key holding Admin over the protocol.
    function test_genesis_leavesTheDeployKeyHoldingNothing() public view {
        VifiGovernance gov = g.governance;
        uint64[5] memory roles =
            [gov.ADMIN_ROLE(), gov.OWNER_ROLE(), gov.CURATOR_ROLE(), gov.ALLOCATOR_ROLE(), gov.GUARDIAN_ROLE()];
        for (uint256 i = 0; i < roles.length; i++) {
            (bool seated,) = gov.hasRole(roles[i], deployer);
            assertFalse(seated, "deploy key stood down");
        }
    }

    function test_genesis_seatsEachHolderInItsRole() public view {
        VifiGovernance gov = g.governance;
        _assertMember(gov, gov.ADMIN_ROLE(), admin);
        _assertMember(gov, gov.OWNER_ROLE(), owner);
        _assertMember(gov, gov.CURATOR_ROLE(), curator);
        _assertMember(gov, gov.ALLOCATOR_ROLE(), allocator);
        _assertMember(gov, gov.GUARDIAN_ROLE(), guardian);
    }

    function test_genesis_putsTheVaultBehindAProxyWithAClosedLogic() public {
        (DataTypes.UpgradeKind kind, address core, address logic) = g.vault.upgradeId();
        assertEq(uint256(kind), uint256(DataTypes.UpgradeKind.Vault));
        assertEq(core, address(g.metaVifi));
        assertEq(CoreProxy.implementationOf(address(g.vault)), logic, "the vault is a proxy");
        address bound = address(uint160(uint256(vm.load(address(g.metaVifi), CORE_VAULT_SLOT))));
        assertEq(bound, address(g.vault), "the core holds the proxy");

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        VifiUSDC(logic).initialize(1 days, 2 days);
    }

    function test_genesis_bindsEveryPointerOnce() public view {
        assertEq(g.metaVifi.factory(), address(g.factory), "factory");
        assertEq(g.metaVifi.keeper(), address(g.keeper), "keeper");
        // `vault` is internal on the core; its binding is proven by the deposit in
        // `CurrencyAdmission.t.sol`, which reaches `putFloat` only through the bound vault.
        // No AYC venue is listed here: listing moved out of genesis.
        assertEq(g.factory.vpammHook(), g.door, "door handed to the factory");
        assertTrue(g.vpammBeacon.isProxy(g.door), "the door is a proxy of the vpAMM beacon");
    }

    /// @dev The pending-loss window the deployed core runs is the one `config.toml` sets, seven days, and the
    /// core starts with no record. A deploy that dropped the read would leave a zero window, which the
    /// constructor refuses by name. The window has no getter, so the core's code is compared with an
    /// implementation built from the parameters genesis takes, with the window written out.
    function test_genesis_carriesThePendingLossWindowFromConfig() public {
        assertTrue(CoreProxy.runsLike(address(g.metaVifi), _expectedImplementation(7 days)), "the committed window");
        assertFalse(CoreProxy.runsLike(address(g.metaVifi), _expectedImplementation(8 days)), "not vacuous");
        assertEq(g.metaVifi.pendingLossSince(), 0, "no loss is pending at deployment");
    }

    /// @dev The timelock genesis deploys is the core's only upgrader. The configured Owner queues, the
    /// configured Guardian runs, the delay is the chain's configured one, and the deploy key holds nothing on it.
    function test_genesis_putsTheUpgradeTimelockBehindTheOwnerAndGuardian() public view {
        TimelockController t = g.upgradeTimelock;
        assertEq(g.metaVifi.upgrader(), address(t), "the core's upgrader");
        assertEq(t.getMinDelay(), 3600, "the Base Sepolia delay");
        assertTrue(t.hasRole(t.PROPOSER_ROLE(), owner), "the Owner proposes");
        assertTrue(t.hasRole(t.CANCELLER_ROLE(), owner), "the Owner cancels");
        assertTrue(t.hasRole(t.EXECUTOR_ROLE(), guardian), "the Guardian executes");
        assertTrue(t.hasRole(t.CANCELLER_ROLE(), guardian), "the Guardian cancels");
        assertFalse(t.hasRole(t.PROPOSER_ROLE(), guardian), "the Guardian does not propose");
        assertFalse(t.hasRole(t.EXECUTOR_ROLE(), owner), "the Owner does not execute");
        bytes32[4] memory roles = [t.DEFAULT_ADMIN_ROLE(), t.PROPOSER_ROLE(), t.EXECUTOR_ROLE(), t.CANCELLER_ROLE()];
        for (uint256 i = 0; i < roles.length; i++) {
            assertFalse(t.hasRole(roles[i], deployer), "the deploy key holds no timelock role");
        }
        assertTrue(t.hasRole(t.DEFAULT_ADMIN_ROLE(), address(t)), "the timelock is its own admin");
    }

    function _expectedImplementation(uint256 pendingLossWindow) internal returns (address) {
        Deploy.GenesisParams memory p = _params();
        return address(
            new MetaVifi(
                p.usdc,
                Deploy.networkConfig(block.chainid).poolManager,
                p.rrMax,
                address(g.governance),
                p.pauseMax,
                p.defendWindow,
                p.defendCapBps,
                MetaVifi.TerminationParams({
                    thetaMinFloor: p.termination.thetaMinFloor,
                    thetaMinCeiling: p.termination.thetaMinCeiling,
                    graceWindow: p.termination.graceWindow,
                    graceWindowFloor: p.termination.graceWindowFloor,
                    graceWindowCeiling: p.termination.graceWindowCeiling,
                    pendingLossWindow: pendingLossWindow
                }),
                address(g.upgradeTimelock)
            )
        );
    }

    /// @dev Once the vault is bound anyone can deposit. If the fees were set after the bind, a deposit
    /// in the gap between the two transactions would pay no entry fee.
    function test_genesis_setsTheVaultFeesBeforeBindingIt() public {
        Deploy.GenesisParams memory p = _params();
        assertGt(p.entryBps, 0, "config sets an entry fee");
        address key = makeAddr("fee order deploy key");
        vm.startStateDiffRecording();
        vm.startPrank(key);
        Deploy.Genesis memory fresh = Deploy.genesis(p, key);
        vm.stopPrank();
        VmSafe.AccountAccess[] memory accesses = vm.stopAndReturnStateDiff();

        uint256 feesAt = type(uint256).max;
        uint256 bindAt = type(uint256).max;
        for (uint256 i = 0; i < accesses.length; i++) {
            if (accesses[i].kind != VmSafe.AccountAccessKind.Call || accesses[i].data.length < 4) continue;
            bytes4 selector = bytes4(accesses[i].data);
            if (accesses[i].account == address(fresh.vault) && selector == VifiUSDC.setFees.selector) feesAt = i;
            if (accesses[i].account == address(fresh.metaVifi) && selector == MetaVifi.setVault.selector) bindAt = i;
        }
        assertLt(feesAt, type(uint256).max, "setFees was called");
        assertLt(bindAt, type(uint256).max, "setVault was called");
        assertLt(feesAt, bindAt, "fees are set before the vault is bound");
    }

    /// @dev The keeper pulls every seed and deposit through the chain's canonical Permit2.
    function test_genesis_bindsTheKeeperToPermit2() public view {
        assertEq(address(g.keeper.permit2()), Addresses.PERMIT2, "the canonical Permit2");
    }

    /// @dev A chain without Permit2 refuses the deploy by name. The keeper only stores the
    /// address, so without the guard it would deploy and fail at the first admission.
    function test_genesis_refusesAChainWithoutPermit2() public {
        KeeperDeployWrapper wrapper = new KeeperDeployWrapper();
        vm.etch(Addresses.PERMIT2, "");
        vm.expectRevert(bytes("permit2"));
        wrapper.keeper(g.metaVifi, g.factory);
    }

    function test_genesis_mapsTheGateToTheCurator() public view {
        bytes4[3] memory curated = [
            IOracleGate.registerCurrency.selector, IOracleGate.bindProofRequest.selector, IOracleGate.setGuard.selector
        ];
        for (uint256 i = 0; i < curated.length; i++) {
            assertEq(
                g.governance.getTargetFunctionRole(address(g.oracleGate), curated[i]),
                g.governance.CURATOR_ROLE(),
                "gate door is the Curator's"
            );
        }
    }

    function test_genesis_mapsTheAnchorResetToTheCuratorAndItsApprovalToTheGuardian() public view {
        assertEq(
            g.governance.getTargetFunctionRole(address(g.oracleGate), IOracleGate.resetAnchor.selector),
            g.governance.CURATOR_ROLE(),
            "the reset is the Curator's"
        );
        assertEq(
            g.governance.getTargetFunctionRole(address(g.oracleGate), IOracleGate.approveAnchorReset.selector),
            g.governance.GUARDIAN_ROLE(),
            "the approval is the Guardian's"
        );
    }

    /// @dev No delay comes from config: genesis grants every role at execution delay 0 and every role grant delay
    /// at 0. The Owner then sets the Curator's delay with the batch `Deploy.curatorDelayCalls` builds, and
    /// the live role carries it from that call.
    function test_genesis_leavesEveryRoleAtDelayZeroAndTheOwnerSetsTheCuratorDelay() public {
        VifiGovernance gov = g.governance;
        address[5] memory holders = [admin, owner, curator, allocator, guardian];
        uint64[5] memory roles =
            [gov.ADMIN_ROLE(), gov.OWNER_ROLE(), gov.CURATOR_ROLE(), gov.ALLOCATOR_ROLE(), gov.GUARDIAN_ROLE()];
        for (uint256 i = 0; i < roles.length; i++) {
            (bool isMember, uint32 executionDelay) = gov.hasRole(roles[i], holders[i]);
            assertTrue(isMember, "holder seated");
            assertEq(executionDelay, 0, "at execution delay 0");
            assertEq(gov.getRoleGrantDelay(roles[i]), 0, "and role grant delay 0");
        }

        SafeBatch.Call[] memory batch = Deploy.curatorDelayCalls(gov, curator, 1 days);
        assertEq(batch.length, 1, "one Owner call");
        vm.prank(owner);
        (bool ok,) = batch[0].to.call(batch[0].data);
        assertTrue(ok, "the Owner Safe's call lands");
        (, uint32 delayNow,,) = gov.getAccess(gov.CURATOR_ROLE(), curator);
        assertEq(delayNow, 1 days, "the Curator carries the delay the Owner set");
    }

    /// @dev A Curator delay is canon's production posture (D72). Genesis calls no Curator door
    /// itself (AYC listing moved out), so a delay passed in the genesis parameters no longer has to
    /// pass a same-broadcast call; the Curator must still end up holding it. The deploy script passes
    /// zero, so this covers the parameter only.
    function test_genesis_carriesAConfiguredCuratorDelay() public {
        Deploy.GenesisParams memory p = _params();
        p.delays = VifiGovernance.Delays({curator: 2 days, grant: 2 days});
        address key = makeAddr("second deploy key");
        vm.startPrank(key);
        Deploy.Genesis memory delayed = Deploy.genesis(p, key);
        vm.stopPrank();

        (bool isCurator, uint32 executionDelay) = delayed.governance.hasRole(delayed.governance.CURATOR_ROLE(), curator);
        assertTrue(isCurator, "curator seated");
        assertEq(executionDelay, 2 days, "and carries the delay passed in the genesis parameters");
    }

    function test_genesis_refusesDeployKeyAsCurator() public {
        Deploy.GenesisParams memory p = _params();
        p.appointment.curator = deployer;
        vm.expectRevert(bytes("deployer is curator"));
        Deploy.genesis(p, deployer);
    }

    function test_genesis_refusesContractDeployerAsAdmin() public {
        Deploy.GenesisParams memory p = _params();
        vm.expectRevert(bytes("deployer is admin"));
        Deploy.genesis(p, admin);
    }

    function test_genesis_refusesContractDeployerAsOwner() public {
        Deploy.GenesisParams memory p = _params();
        vm.expectRevert(bytes("deployer is owner"));
        Deploy.genesis(p, owner);
    }

    function test_genesis_refusesDeployKeyAsAllocator() public {
        Deploy.GenesisParams memory p = _params();
        p.appointment.allocator = deployer;
        vm.expectRevert(bytes("deployer is allocator"));
        Deploy.genesis(p, deployer);
    }

    function test_genesis_refusesDeployKeyAsGuardian() public {
        Deploy.GenesisParams memory p = _params();
        p.appointment.guardian = deployer;
        vm.expectRevert(bytes("deployer is guardian"));
        Deploy.genesis(p, deployer);
    }

    function _assertMember(VifiGovernance gov, uint64 role, address holder) internal view {
        (bool seated,) = gov.hasRole(role, holder);
        assertTrue(seated, "holder seated");
    }
}
