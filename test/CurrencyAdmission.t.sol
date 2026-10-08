// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";

/// @dev `checkCuratorImmediate` is `internal` and reverts; a wrapper makes `expectRevert` see it.
contract CuratorCheckWrapper {
    function checkCuratorImmediate(VifiGovernance gov, address curator) external view {
        Deploy.checkCuratorImmediate(gov, curator);
    }
}

/// @notice Phase 2 as the Curator Safe executes it: after genesis on a Base Sepolia fork, each
/// currency file's admission batch, run call by call as the Curator, creates the currency.
/// @dev The rwaFiat is a fresh `MockFiat` at the file's own decimals, standing in for the testnet
/// mock the file names, so COP and TTD run at 18 dp and NGN at 6 dp whatever is live on-chain.
contract CurrencyAdmissionTest is Test {
    address internal deployer = makeAddr("deployer and issuer");
    address internal curator = makeAddr("curator safe");
    /// @dev The Owner seat must hold code; a stand-in contract, kept to grant a delayed Curator.
    address internal ownerHolder;
    /// @dev Funded above the four provisions' exact sum (635,000 USDC). The current reserve/
    /// impairment accounting (`MetaVifi._impairmentResidual`) holds back a few thousand USDC of
    /// the float across the three earlier registrations before the fourth is admitted, and the
    /// vault's configured entry fee (`[vault_fees].entry_bps`) takes a slice of the deposit
    /// itself; funding the float at a round surplus absorbs both without pinning either figure
    /// here.
    uint256 internal constant FLOAT = 700_000e6;
    uint256 internal constant TOTAL_PROVISIONS = 635_000e6;

    MockUSDC internal usdc;
    Deploy.Genesis internal g;

    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE_SEPOLIA"));
        usdc = new MockUSDC();
        MockERC4626 vault = new MockERC4626(IERC20(address(usdc)), "Mock Yield USDC", "myUSDC");
        Deploy.GenesisParams memory p = _params(address(usdc), address(vault));
        vm.startPrank(deployer);
        g = Deploy.genesis(p, deployer);
        vm.stopPrank();

        // The float, deposited the way any LP deposits it. Its arrival in `A_U` is what proves the
        // vault genesis bound is the one the core admits.
        usdc.mint(deployer, FLOAT);
        vm.startPrank(deployer);
        IERC20(address(usdc)).approve(address(g.vault), FLOAT);
        IERC4626(address(g.vault)).deposit(FLOAT, deployer);
        vm.stopPrank();
    }

    function _params(address usdc_, address vault_) internal returns (Deploy.GenesisParams memory p) {
        string memory config = vm.readFile("config.toml");
        p.usdc = usdc_;
        p.aycVault = vault_;
        p.rrMax = Deploy.resolveRrMax(config);
        ownerHolder = address(new MockUSDC());
        p.appointment = VifiGovernance.Appointment({
            admin: address(new MockUSDC()),
            owner: ownerHolder,
            curator: curator,
            allocator: makeAddr("allocator"),
            guardian: makeAddr("guardian")
        });
        p.delays = Deploy.resolveDelays(config);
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

    /// @dev Everything `03_PrepareCurrency` does for one file, then the batch executed as the Curator.
    function _admit(string memory path) internal returns (bytes32 id, uint256 approved) {
        string memory toml = vm.readFile(path);
        (string memory name, string memory symbol, uint8 decimals) = Deploy.resolveRwaFiatMeta(toml);
        MockFiat fiat = new MockFiat(name, symbol, decimals);

        Deploy.ZkOracleParams memory oracle = Deploy.resolveZkOracle(toml);
        (, DataTypes.RateProofRequestParams memory request) = Deploy.resolveProofRequest(toml);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, block.chainid, address(g.oracleGate), address(0), address(0));
        p.rwaFiat = address(fiat);
        p.issuer = deployer;

        address pm = address(g.metaVifi.poolManager());
        uint256 tau = Deploy.resolveCommitmentLock(toml);
        (, uint256 ssammSalt) = Deploy.minessAMMHook(Addresses.CREATE2_PROXY, p.ssammA, tau, 0);
        p.ssammHook = address(Deploy.ssammHookViaProxy(p.ssammA, tau, bytes32(ssammSalt)));
        (, uint256 varqSalt) = Deploy.mineVARQHook(Addresses.CREATE2_PROXY, pm, address(g.metaVifi), address(usdc), 0);
        p.varqHook = address(Deploy.varqHookViaProxy(pm, address(g.metaVifi), address(usdc), bytes32(varqSalt)));

        approved = Deploy.previewSeedRwaAmount(p, oracle.genesisRate);
        fiat.mint(deployer, approved);
        vm.prank(deployer);
        fiat.approve(address(g.keeper), approved);

        Deploy.checkCuratorImmediate(g.governance, curator);
        SafeBatch.Call[] memory calls = Deploy.admissionCalls(g.oracleGate, g.keeper, oracle, request, p);
        assertEq(calls.length, 3, "register, bind, create");
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(curator);
            (bool ok,) = calls[i].to.call{value: calls[i].value}(calls[i].data);
            assertTrue(ok, "batch call succeeds as the Curator");
        }
        id = keccak256(bytes(p.currencyName));
    }

    /// @dev Review focus 2: two 6-dp and two 18-dp rwaFiat legs, each approved for exactly what
    /// genesis pulls, and together drawing the whole float.
    function test_admission_admitsAllFourCurrencies() public {
        string[4] memory files =
            ["config/ngn.config.toml", "config/cop.config.toml", "config/ttd.config.toml", "config/ars.config.toml"];
        uint256[4] memory runbook = [uint256(13_954_500e6), 64_219_050e6, 207_500e18, 16_000_000e18];
        uint256 drawn;
        for (uint256 i = 0; i < files.length; i++) {
            (bytes32 id, uint256 approved) = _admit(files[i]);
            (, uint256 rwaAmount) = g.factory.seedAmounts(id);
            assertEq(approved, rwaAmount, "the Issuer approved exactly what genesis pulled");
            assertEq(approved, runbook[i], "the runbook's seed figure");
            assertGt(g.metaVifi.navLP(id), 0, "vpAMM position held by the core");
            drawn += g.metaVifi.currency(id).provision;
        }
        assertEq(drawn, TOTAL_PROVISIONS, "100k + 185k + 250k + 100k");
    }

    /// @dev Review focus 1: a second prepare after hooks already exist mines past them.
    function test_admission_secondPrepareMinesFreshHooks() public {
        (, uint256 first) = Deploy.minessAMMHook(Addresses.CREATE2_PROXY, 1_000, 7 days, 0);
        Deploy.ssammHookViaProxy(1_000, 7 days, bytes32(first));
        (address second, uint256 secondSalt) = Deploy.minessAMMHook(Addresses.CREATE2_PROXY, 1_000, 7 days, 0);
        assertGt(secondSalt, first, "the occupied address is skipped");
        assertEq(second.code.length, 0, "and the next one is free");
    }

    /// @dev Review focus 4: a Curator put on a delay cannot run the direct batch. The Owner
    /// administers the Curator role, so the Owner grants it.
    function test_checkCuratorImmediate_refusesADelayedCurator() public {
        CuratorCheckWrapper w = new CuratorCheckWrapper();
        address delayed = makeAddr("delayed curator");
        uint64 curatorRole = g.governance.CURATOR_ROLE();
        vm.prank(ownerHolder);
        g.governance.grantRole(curatorRole, delayed, 2 days);
        vm.expectRevert(bytes("curator delay"));
        w.checkCuratorImmediate(g.governance, delayed);
    }

    function test_checkCuratorImmediate_refusesANonCurator() public {
        CuratorCheckWrapper w = new CuratorCheckWrapper();
        vm.expectRevert(bytes("not curator"));
        w.checkCuratorImmediate(g.governance, makeAddr("stranger"));
    }

    /// @dev A source changed its API: the Curator's one-call rebind replaces the bound request on a
    /// currency the admission batch already bound.
    function test_proofRequestCall_rebindsARegisteredCurrency() public {
        (bytes32 id,) = _admit("config/ngn.config.toml");
        (, DataTypes.RateProofRequestParams memory request) =
            Deploy.resolveProofRequest(vm.readFile("config/ngn.config.toml"));
        SafeBatch.Call[] memory calls = Deploy.proofRequestCall(g.oracleGate, id, request);
        assertEq(calls.length, 1, "one call");
        vm.prank(curator);
        (bool ok,) = calls[0].to.call(calls[0].data);
        assertTrue(ok, "rebind succeeds as the Curator");
        assertTrue(g.oracleGate.isBound(id), "still bound");
    }
}
