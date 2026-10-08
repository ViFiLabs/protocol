// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice Phase 1 as `DeployVifi` broadcasts it: `Deploy.genesis` on a Base Sepolia fork, signed by
/// an arbitrary key, handing all five roles to holders that are not that key.
contract DeployGenesisTest is Test {
    address internal deployer = makeAddr("any deploy key");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian = makeAddr("guardian");
    /// @dev The Admin and the Owner must hold code; two stand-in contracts deployed in `setUp`.
    address internal admin;
    address internal owner;

    MockUSDC internal usdc;
    MockERC4626 internal vault;
    Deploy.Genesis internal g;

    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE_SEPOLIA"));
        admin = address(new MockUSDC());
        owner = address(new MockUSDC());
        usdc = new MockUSDC();
        vault = new MockERC4626(IERC20(address(usdc)), "Mock Yield USDC", "myUSDC");

        Deploy.GenesisParams memory p = _params();
        vm.startPrank(deployer);
        g = Deploy.genesis(p, deployer);
        vm.stopPrank();
    }

    function _params() internal view returns (Deploy.GenesisParams memory p) {
        string memory config = vm.readFile("config.toml");
        p.usdc = address(usdc);
        p.aycVault = address(vault);
        p.rrMax = Deploy.resolveRrMax(config);
        p.appointment = VifiGovernance.Appointment({
            admin: admin, owner: owner, curator: curator, allocator: allocator, guardian: guardian
        });
        p.delays = Deploy.resolveDelays(config, block.chainid);
        p.executionWindow = Deploy.resolveExecutionWindow(config);
        p.pauseMax = Deploy.resolvePauseMax(config);
        p.defendWindow = Deploy.resolveDefendWindow(config);
        p.defendCapBps = Deploy.resolveDefendCapBps(config);
        p.maxGamma = Deploy.resolveMaxGamma(config);
        p.termination = Deploy.resolveTermination(config);
        p.maxGainBps = Deploy.resolveMaxGainBps(config);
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

    function test_genesis_bindsEveryPointerOnce() public view {
        assertEq(g.metaVifi.factory(), address(g.factory), "factory");
        assertEq(g.metaVifi.keeper(), address(g.keeper), "keeper");
        // `vault` is internal on the core; its binding is proven by the deposit in
        // `CurrencyAdmission.t.sol`, which reaches `putFloat` only through the bound vault.
        assertEq(address(g.metaVifi.adapter()), address(g.adapter), "ayc venue bound in genesis");
        assertEq(address(g.adapter.vault()), address(vault), "venue over the configured vault");
        assertEq(g.factory.vpammHook(), g.door, "door handed to the factory");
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

    /// @dev A Curator delay is canon's production posture (D72), and the deploy key is seated as
    /// Curator to call `setAdapter`. Seated WITH that delay it could not call it immediately, and
    /// genesis would revert; the configured Curator must still end up holding the delay.
    function test_genesis_carriesAConfiguredCuratorDelay() public {
        Deploy.GenesisParams memory p = _params();
        p.delays = VifiGovernance.Delays({curator: 2 days, grant: 2 days});
        address key = makeAddr("second deploy key");
        vm.startPrank(key);
        Deploy.Genesis memory delayed = Deploy.genesis(p, key);
        vm.stopPrank();

        (bool isCurator, uint32 executionDelay) = delayed.governance.hasRole(delayed.governance.CURATOR_ROLE(), curator);
        assertTrue(isCurator, "configured curator seated");
        assertEq(executionDelay, 2 days, "and carries the configured delay");
        assertEq(address(delayed.metaVifi.adapter()), address(delayed.adapter), "the venue still bound in genesis");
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
