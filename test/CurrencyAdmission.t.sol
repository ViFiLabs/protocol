// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {ProposeCurrencyAdmission} from "script/propose/ProposeCurrencyAdmission.s.sol";
import {SignIssuerPermit} from "script/interactions/SignIssuerPermit.s.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {IUpgradeId} from "src/interfaces/IUpgradeId.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @dev A wrapper exposes the helper's revert to `expectRevert`.
contract CuratorCheckWrapper {
    function curatorDelay(VifiGovernance gov, address curator, SafeBatch.Call[] memory calls)
        external
        view
        returns (uint32)
    {
        return Deploy.curatorDelay(gov, curator, calls);
    }
}

/// @dev The hook checks behind an external call. They deploy a reference beacon and logic before they
/// compare, and a create that succeeds would take the place of the call `vm.expectRevert` waits for.
contract HookCheckWrapper {
    function check(
        address ssamm,
        address varq,
        uint256 a,
        uint256 tau,
        uint256 ssammSalt,
        uint256 varqSalt,
        MetaVifi metaVifi
    ) external {
        Deploy.checkAdmissionHooks(ssamm, varq, a, tau, ssammSalt, varqSalt, metaVifi);
    }
}

/// @dev A wrapper exposes `checkIssuerPermit`'s refusals to `expectRevert`.
contract IssuerPermitCheckWrapper {
    function check(
        VifiKeeper keeper,
        ViFiFactory.CurrencyParams memory p,
        uint256 genesisRate,
        VifiKeeper.IssuerPermit memory permit,
        uint256 seed,
        uint32 delay
    ) external view {
        Deploy.checkIssuerPermit(keeper, p, genesisRate, permit, seed, delay);
    }
}

/// @dev Exposes the permit file `sign-issuer-permit` writes and `propose-currency-admission` reads.
contract IssuerPermitFileWrapper is ScriptUtils {
    function write(VifiKeeper.IssuerPermit memory permit) external returns (string memory) {
        return _writeIssuerPermit(address(1), "PERMITTEST", address(2), address(3), permit, bytes32(uint256(4)));
    }

    function read(string memory path) external view returns (VifiKeeper.IssuerPermit memory) {
        return _readIssuerPermit(path);
    }
}

contract CuratorSimulationWrapper is ScriptUtils {
    function simulate(VifiGovernance gov, address curator, SafeBatch.Call[] memory calls, uint32 delay) external {
        _simulateCuratorBatch(gov, curator, calls, delay);
    }
}

/// @dev A HookBeacon from another source: the same behaviour and one more function.
contract OtherBuildBeacon is HookBeacon {
    constructor(address core, DataTypes.UpgradeKind kind, uint160 flags, address implementation)
        HookBeacon(core, kind, flags, implementation)
    {}

    function otherBuild() external pure returns (bool) {
        return true;
    }
}

/// @dev A contract that reports an honest hook's settings through the getters the factory and the
/// core read, and is not the first-party hook. Its code is etched at an address whose low bits are
/// the hook's permission flags.
contract LookAlikeHook {
    uint256 public immutable amplification;
    uint256 public immutable commitmentLock;
    address public immutable metaVifi;
    address public immutable usdc;

    constructor(uint256 a, uint256 tau, address _metaVifi, address usdc_) {
        amplification = a;
        commitmentLock = tau;
        metaVifi = _metaVifi;
        usdc = usdc_;
    }

    function currencyId() external pure returns (bytes32) {
        return bytes32(0);
    }

    function poolKey() external pure returns (PoolKey memory key) {
        return key;
    }
}

contract ProposeCurrencyAdmissionHarness is ProposeCurrencyAdmission {
    function admissionGate(address keeper, string memory path) external view returns (OracleGate, address) {
        Context memory c = _context(keeper, path);
        return (c.gate, c.params.rateSource);
    }
}

/// @notice Phase 2 as the Curator Safe executes it: after genesis on a Base Sepolia fork, each
/// currency file's admission batch, run call by call as the Curator, creates the currency.
/// @dev The rwaFiat is a fresh `MockFiat` at the file's own decimals, standing in for the testnet
/// mock the file names, so COP and TTD run at 18 dp and NGN at 6 dp whatever is live on-chain.
contract CurrencyAdmissionTest is Test {
    address internal deployer;
    uint256 internal deployerKey;
    IssuerPermitCheckWrapper internal permitCheck;
    address internal curator = makeAddr("curator safe");
    address internal guardian = makeAddr("guardian");
    /// @dev The Owner seat must hold code; a stand-in contract, kept to grant a delayed Curator.
    address internal ownerHolder;
    /// @dev The float legs of the four provisions sum to 571,500 USDC (90% of 635,000; the Issuers
    /// pay the other 63,500). The fourth admission also has to clear the buffer floor, `navL() / 100`,
    /// and the vault's entry fee (`[vault_fees].entry_bps`, 25) takes a slice of the deposit, so the
    /// least that admits all four is 571,500 / 0.99 / 0.9975 = 578,719.2 USDC. 580,000 is the round
    /// figure `script/README.md` documents, and this test is what keeps that figure true.
    uint256 internal constant FLOAT = 580_000e6;
    uint256 internal constant TOTAL_PROVISIONS = 635_000e6;
    uint256 internal constant TOTAL_FLOAT_LEGS = 571_500e6;
    uint256 internal constant TOTAL_ISSUER_STAKES = 63_500e6;
    /// @dev The launch fee rate, 20 bps in WAD.
    uint256 internal constant LAUNCH_GAMMA = 0.002e18;
    /// @dev The NGN file's Base Sepolia `rwa` and `issuer`, which a test replaces with its own fiat and an Issuer
    /// whose key it holds.
    string internal constant NGN_SEPOLIA_RWA = "0x40177725C6a68f33F483D1D702aC4aA6A9c0BFa2";
    string internal constant NGN_SEPOLIA_ISSUER = "0x8f147BBB6DD8Bea7afB32B2E78075aCA5b22f617";

    MockUSDC internal usdc;
    Deploy.Genesis internal g;

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        (deployer, deployerKey) = makeAddrAndKey("deployer and issuer");
        permitCheck = new IssuerPermitCheckWrapper();
        usdc = new MockUSDC();
        Deploy.GenesisParams memory p = _params(address(usdc));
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

    function _params(address usdc_) internal returns (Deploy.GenesisParams memory p) {
        string memory config = vm.readFile("config.toml");
        p.usdc = usdc_;
        p.rrMax = Deploy.resolveRrMax(config);
        ownerHolder = address(new MockUSDC());
        p.appointment = VifiGovernance.Appointment({
            admin: address(new MockUSDC()),
            owner: ownerHolder,
            curator: curator,
            allocator: makeAddr("allocator"),
            guardian: guardian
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

    /// @dev What `sign-issuer-permit` produces for `p`: the Issuer's signature over exactly these
    /// params at `genesisRate`, capped at `usdcAmount` and `rwaAmount`, valid for `delay` plus a day.
    function _signIssuerPermit(
        ViFiFactory.CurrencyParams memory p,
        uint256 genesisRate,
        uint256 usdcAmount,
        uint256 rwaAmount,
        uint32 delay
    ) internal view returns (VifiKeeper.IssuerPermit memory permit) {
        permit = VifiKeeper.IssuerPermit({
            usdcAmount: usdcAmount,
            rwaAmount: rwaAmount,
            nonce: Deploy.issuerPermitNonce(g.keeper, p.currencyName, block.chainid),
            deadline: block.timestamp + delay + 1 days,
            signature: ""
        });
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(deployerKey, Deploy.issuerPermitDigest(g.keeper, p, genesisRate, permit));
        permit.signature = abi.encodePacked(r, s, v);
    }

    /// @dev The params and Issuer permit of the most recent `_admit`, for a test that rechecks them.
    ViFiFactory.CurrencyParams internal lastParams;
    VifiKeeper.IssuerPermit internal lastPermit;

    /// @dev The proposal's half of `_admit`: the Issuer signs for exactly `p`, the permit is checked
    /// as `propose-currency-admission` checks it, and the batch carries it.
    function _propose(
        Deploy.ZkOracleParams memory oracle,
        DataTypes.RateProofRequestParams memory request,
        ViFiFactory.CurrencyParams memory p,
        uint256 approved
    ) internal returns (SafeBatch.Call[] memory calls, uint32 delay) {
        // The delay depends only on the calls' targets and selectors, not the permit inside them.
        delay = Deploy.curatorDelay(
            g.governance, curator, Deploy.admissionCalls(g.oracleGate, g.keeper, oracle, request, p, lastPermit)
        );
        lastPermit = _signIssuerPermit(p, oracle.genesisRate, GenesisMath.issuerUsdc(p.provision), approved, delay);
        lastParams = p;
        calls = Deploy.admissionCalls(g.oracleGate, g.keeper, oracle, request, p, lastPermit);
        Deploy.checkIssuerPermit(g.keeper, p, oracle.genesisRate, lastPermit, approved, delay);
    }

    /// @dev What `deploy-currency-hooks` does: mine and deploy both hooks.
    function _deployHooks(uint256 a, uint256 tau) internal returns (address ssammHook, address varqHook) {
        (, uint256 ssammSalt) = Deploy.minessAMMHook(g.ssammBeacon, a, tau, 0);
        ssammHook = address(Deploy.ssammHook(g.ssammBeacon, a, tau, bytes32(ssammSalt)));
        (, uint256 varqSalt) = Deploy.mineVARQHook(g.varqBeacon, 0);
        varqHook = address(Deploy.varqHook(g.varqBeacon, bytes32(varqSalt)));
    }

    function test_proposal_readsTheFactoryOracleGate() public {
        ProposeCurrencyAdmissionHarness proposal = new ProposeCurrencyAdmissionHarness();
        (OracleGate target, address source) = proposal.admissionGate(address(g.keeper), "config/ngn.config.toml");
        assertEq(address(target), address(g.oracleGate));
        assertEq(source, address(g.oracleGate));
    }

    /// @dev Everything `ProposeCurrencyAdmission` does for one file, then the batch executed as the Curator.
    function _admit(string memory path) internal returns (bytes32 id, uint256 approved) {
        string memory toml = vm.readFile(path);
        // TTD ships without a max source age until the bank's date history is read, and the admission
        // batch refuses such a file, so this test supplies one.
        if (!vm.keyExistsToml(toml, ".zk_oracle.max_source_age")) {
            toml = vm.replace(toml, 'date_format = "iso"', 'date_format = "iso"\nmax_source_age = 604800');
        }
        (string memory name, string memory symbol, uint8 decimals) = Deploy.resolveRwaFiatMeta(toml);
        MockFiat fiat = new MockFiat(name, symbol, decimals);

        Deploy.ZkOracleParams memory oracle = Deploy.resolveZkOracle(toml);
        (, DataTypes.RateProofRequestParams memory request) = Deploy.resolveProofRequest(toml);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveAdmissionCurrency(toml, block.chainid, g.metaVifi, address(0), address(0));
        p.rwaFiat = address(fiat);
        p.issuer = deployer;

        (p.ssammHook, p.varqHook) = _deployHooks(p.ssammA, Deploy.resolveCommitmentLock(toml));

        approved = Deploy.previewSeedRwaAmount(p, oracle.genesisRate);
        uint256 stake = GenesisMath.issuerUsdc(p.provision);
        fiat.mint(deployer, approved);
        usdc.mint(deployer, stake);
        vm.startPrank(deployer);
        fiat.approve(Addresses.PERMIT2, approved);
        IERC20(address(usdc)).approve(Addresses.PERMIT2, stake);
        vm.stopPrank();

        (SafeBatch.Call[] memory calls, uint32 delay) = _propose(oracle, request, p, approved);
        assertEq(calls.length, 3, "register, bind, create");
        if (delay == 0) {
            _runCalls(curator, calls);
        } else {
            _runCalls(curator, Deploy.scheduleCalls(g.governance, calls));
            vm.warp(block.timestamp + delay);
            _runCalls(curator, Deploy.executeCalls(g.governance, calls));
        }
        id = keccak256(bytes(p.currencyName));
    }

    /// @dev Review focus 2: two 6-dp and two 18-dp rwaFiat legs, each approved to Permit2 and
    /// signed for exactly what genesis pulls, and together drawing 90% of the four provisions.
    function test_admission_admitsAllFourCurrencies() public {
        string[4] memory files =
            ["config/ngn.config.toml", "config/cop.config.toml", "config/ttd.config.toml", "config/ars.config.toml"];
        uint256[4] memory runbook = [uint256(13_954_500e6), 64_219_050e6, 207_500e18, 16_000_000e18];
        uint256 drawn;
        uint256 aUBefore = g.metaVifi.aU();
        uint256 custodyBefore = usdc.balanceOf(address(g.metaVifi));
        for (uint256 i = 0; i < files.length; i++) {
            (bytes32 id, uint256 approved) = _admit(files[i]);
            (, uint256 rwaAmount) = g.factory.seedAmounts(id);
            assertEq(approved, rwaAmount, "the Issuer approved exactly what genesis pulled");
            assertEq(approved, runbook[i], "the runbook's seed figure");
            assertGt(g.metaVifi.navLP(id), 0, "vpAMM position held by the core");
            drawn += g.metaVifi.currency(id).provision;
        }
        assertEq(drawn, TOTAL_PROVISIONS, "100k + 185k + 250k + 100k");
        assertEq(aUBefore - g.metaVifi.aU(), TOTAL_FLOAT_LEGS, "the float paid 90% of each provision");
        assertEq(
            usdc.balanceOf(address(g.metaVifi)) - custodyBefore, TOTAL_ISSUER_STAKES, "and the Issuers paid the rest"
        );
    }

    /// @dev Each currency file's fee block resolves to the launch rate, 20 bps in WAD, and the factory
    /// built from `[fees].max_gamma` admits the currency at that rate: the core records it unchanged.
    function test_admission_everyConfigAdmitsAtTheLaunchGamma() public {
        string[4] memory files =
            ["config/ngn.config.toml", "config/cop.config.toml", "config/ttd.config.toml", "config/ars.config.toml"];
        uint256 maxGamma = Deploy.resolveMaxGamma(vm.readFile("config.toml"));
        assertLt(LAUNCH_GAMMA, maxGamma, "the launch rate sits under the ceiling");
        for (uint256 i = 0; i < files.length; i++) {
            ViFiFactory.CurrencyParams memory p =
                Deploy.resolveCurrency(vm.readFile(files[i]), block.chainid, address(0), address(0), address(0));
            assertEq(p.gamma, LAUNCH_GAMMA, files[i]);
            (bytes32 id,) = _admit(files[i]);
            assertEq(g.metaVifi.currency(id).gamma, LAUNCH_GAMMA, "the core holds the launch rate");
        }
    }

    /// @dev Review focus 1: a second prepare finds the proxy of the first while no currency has it, and mines
    /// past it once one does.
    function test_admission_secondPrepareReusesAnUnboundProxyAndSkipsABoundOne() public {
        string memory toml = vm.readFile("config/ngn.config.toml");
        uint256 a = Deploy.resolveAdmissionCurrency(toml, block.chainid, g.metaVifi, address(0), address(0)).ssammA;
        uint256 tau = Deploy.resolveCommitmentLock(toml);
        (address first, uint256 firstSalt) = Deploy.minessAMMHook(g.ssammBeacon, a, tau, 0);
        Deploy.ssammHook(g.ssammBeacon, a, tau, bytes32(firstSalt));

        (address again, uint256 againSalt) = Deploy.minessAMMHook(g.ssammBeacon, a, tau, 0);
        assertEq(again, first, "an unbound proxy is found again");
        assertEq(againSalt, firstSalt, "at the same salt");

        _admit("config/ngn.config.toml");
        assertTrue(ssAMMHook(first).currencyId() != bytes32(0), "the admission bound it");

        (address next, uint256 nextSalt) = Deploy.minessAMMHook(g.ssammBeacon, a, tau, 0);
        assertGt(nextSalt, firstSalt, "the bound proxy is skipped");
        assertEq(next.code.length, 0, "and the next one is free");
    }

    /// @dev The same for the VARQ hook, whose proxies differ by their salt alone.
    function test_admission_secondPrepareReusesAnUnboundVarqProxyAndSkipsABoundOne() public {
        (address first, uint256 firstSalt) = Deploy.mineVARQHook(g.varqBeacon, 0);
        Deploy.varqHook(g.varqBeacon, bytes32(firstSalt));

        (address again, uint256 againSalt) = Deploy.mineVARQHook(g.varqBeacon, 0);
        assertEq(again, first, "an unbound proxy is found again");
        assertEq(againSalt, firstSalt, "at the same salt");

        _admit("config/ngn.config.toml");
        assertTrue(VARQHook(first).currencyId() != bytes32(0), "the admission bound it");

        (address next, uint256 nextSalt) = Deploy.mineVARQHook(g.varqBeacon, 0);
        assertGt(nextSalt, firstSalt, "the bound proxy is skipped");
        assertEq(next.code.length, 0, "and the next one is free");
    }

    function test_admission_regeneratedBatchReusesHookCode() public {
        string memory toml = vm.readFile("config/ngn.config.toml");
        Deploy.ZkOracleParams memory oracle = Deploy.resolveZkOracle(toml);
        (, DataTypes.RateProofRequestParams memory request) = Deploy.resolveProofRequest(toml);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveAdmissionCurrency(toml, block.chainid, g.metaVifi, address(0), address(0));
        uint256 tau = Deploy.resolveCommitmentLock(toml);
        (, uint256 ssammSalt) = Deploy.minessAMMHook(g.ssammBeacon, p.ssammA, tau, 0);
        p.ssammHook = address(Deploy.ssammHook(g.ssammBeacon, p.ssammA, tau, bytes32(ssammSalt)));
        (, uint256 varqSalt) = Deploy.mineVARQHook(g.varqBeacon, 0);
        p.varqHook = address(Deploy.varqHook(g.varqBeacon, bytes32(varqSalt)));
        uint256 ssammSize = p.ssammHook.code.length;
        uint256 varqSize = p.varqHook.code.length;
        Deploy.checkAdmissionHooks(p.ssammHook, p.varqHook, p.ssammA, tau, ssammSalt, varqSalt, g.metaVifi);
        VifiKeeper.IssuerPermit memory permit;
        SafeBatch.Call[] memory first = Deploy.admissionCalls(g.oracleGate, g.keeper, oracle, request, p, permit);
        Deploy.checkAdmissionHooks(p.ssammHook, p.varqHook, p.ssammA, tau, ssammSalt, varqSalt, g.metaVifi);
        SafeBatch.Call[] memory second = Deploy.admissionCalls(g.oracleGate, g.keeper, oracle, request, p, permit);
        assertEq(keccak256(abi.encode(first)), keccak256(abi.encode(second)), "same batch calls");
        assertEq(p.ssammHook.code.length, ssammSize, "ssamm code unchanged");
        assertEq(p.varqHook.code.length, varqSize, "varq code unchanged");
    }

    /// @dev A hook contract reports its own settings through plain view calls -
    /// amplification, commitment lock, pool manager - so a counterfeit contract could return
    /// whatever a proposal expects. The address a real hook can only reach by CREATE2 is a
    /// function of its exact creation code and constructor arguments, so a mismatched salt (the
    /// same salt a counterfeit's deployer would need to guess) must refuse, not merely mismatch
    /// a getter.
    function test_checkAdmissionHooks_refusesAnSsammAddressTheSaltDidNotProduce() public {
        HookSet memory h = _honestHooks(vm.readFile("config/ngn.config.toml"));
        HookCheckWrapper hooks = new HookCheckWrapper();
        vm.expectRevert(bytes("ssamm hook address"));
        hooks.check(h.ssamm, h.varq, h.a, h.tau, h.ssammSalt + 1, h.varqSalt, g.metaVifi);
    }

    /// @dev One refusal per test: a second `expectRevert` after an internal call that reverted is never reached.
    function test_checkAdmissionHooks_refusesAVarqAddressTheSaltDidNotProduce() public {
        HookSet memory h = _honestHooks(vm.readFile("config/ngn.config.toml"));
        HookCheckWrapper hooks = new HookCheckWrapper();
        vm.expectRevert(bytes("varq hook address"));
        hooks.check(h.ssamm, h.varq, h.a, h.tau, h.ssammSalt, h.varqSalt + 1, g.metaVifi);
    }

    struct HookSet {
        address ssamm;
        address varq;
        uint256 ssammSalt;
        uint256 varqSalt;
        uint256 a;
        uint256 tau;
    }

    /// @dev The two first-party hooks of `toml`, deployed the way `deploy-currency-hooks` does, with
    /// the salts it prints.
    function _honestHooks(string memory toml) internal returns (HookSet memory h) {
        h.a = Deploy.resolveAdmissionCurrency(toml, block.chainid, g.metaVifi, address(0), address(0)).ssammA;
        h.tau = Deploy.resolveCommitmentLock(toml);
        (, h.ssammSalt) = Deploy.minessAMMHook(g.ssammBeacon, h.a, h.tau, 0);
        h.ssamm = address(Deploy.ssammHook(g.ssammBeacon, h.a, h.tau, bytes32(h.ssammSalt)));
        (, h.varqSalt) = Deploy.mineVARQHook(g.varqBeacon, 0);
        h.varq = address(Deploy.varqHook(g.varqBeacon, bytes32(h.varqSalt)));
    }

    /// @dev A look-alike of a hook of `h`, at an address with the permission bits `flags`.
    function _lookAlike(HookSet memory h, uint160 flags, string memory label) internal returns (address at) {
        at = address((uint160(uint256(keccak256(bytes(label)))) & ~Hooks.ALL_HOOK_MASK) | flags);
        vm.etch(at, address(new LookAlikeHook(h.a, h.tau, address(g.metaVifi), address(usdc))).code);
    }

    /// @dev The `sign-issuer-permit` script for `path`, with the Issuer a contract (a Safe), so the
    /// script writes the digest and needs no keystore. Built apart from the call so a test's
    /// `expectRevert` meets the script's own revert.
    function _signIssuerScript(string memory path) internal returns (SignIssuerPermit) {
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveAdmissionCurrency(vm.readFile(path), block.chainid, g.metaVifi, address(0), address(0));
        vm.etch(p.issuer, hex"00");
        return new SignIssuerPermit();
    }

    function test_signIssuerPermit_signsTheFirstPartyHooks() public {
        string memory path = "config/ngn.config.toml";
        string memory typedPath = "output/permits/84532/ngn.typed-data.json";
        if (vm.exists(typedPath)) vm.removeFile(typedPath);
        HookSet memory h = _honestHooks(vm.readFile(path));
        VifiKeeper.IssuerPermit memory permit = _signIssuerScript(path)
            .run(address(g.keeper), path, h.ssamm, h.varq, h.ssammSalt, h.varqSalt, block.timestamp + 1 days);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveAdmissionCurrency(vm.readFile(path), block.chainid, g.metaVifi, h.ssamm, h.varq);
        assertEq(permit.usdcAmount, GenesisMath.issuerUsdc(p.provision), "the permit covers the Issuer's stake");
        assertEq(permit.deadline, block.timestamp + 1 days, "and carries the deadline asked for");
        assertEq(permit.signature.length, 0, "a contract Issuer's permit is written unsigned");
        assertTrue(vm.exists(typedPath), "with the typed data its owners sign");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The permit an Issuer signs itself             */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What one run of `sign-issuer-permit` leaves for an Issuer that is an account whose key the test holds.
    struct IssuerRun {
        string config;
        string permitPath;
        string typedData;
        ViFiFactory.CurrencyParams params;
        uint256 genesisRate;
        VifiKeeper.IssuerPermit permit;
    }

    /// @dev NGN's file with the Issuer set to the test's key and the fiat set to a fresh mock, under a name of
    /// its own, written to `output/`.
    function _eoaIssuerConfig(string memory name, address rwa) internal returns (string memory path) {
        string memory text = vm.readFile("config/ngn.config.toml");
        text = vm.replace(text, NGN_SEPOLIA_RWA, vm.toString(rwa));
        text = vm.replace(text, NGN_SEPOLIA_ISSUER, vm.toString(deployer));
        text = vm.replace(text, 'currency_name = "NGN"', string.concat('currency_name = "', name, '"'));
        vm.createDir("output", true);
        path = string.concat("output/test-sign-issuer-permit-", name, ".toml");
        vm.writeFile(path, text);
    }

    /// @dev Runs the script for an account Issuer. No caller is pranked: the script loads no key.
    function _runSignIssuerPermit(string memory name) internal returns (IssuerRun memory r) {
        (string memory fiatName, string memory symbol, uint8 decimals) =
            Deploy.resolveRwaFiatMeta(vm.readFile("config/ngn.config.toml"));
        r.config = _eoaIssuerConfig(name, address(new MockFiat(fiatName, symbol, decimals)));
        string memory lower = vm.toLowercase(name);
        r.permitPath = string.concat("output/permits/84532/", lower, ".json");
        string memory typedPath = string.concat("output/permits/84532/", lower, ".typed-data.json");
        if (vm.exists(r.permitPath)) vm.removeFile(r.permitPath);
        if (vm.exists(typedPath)) vm.removeFile(typedPath);

        string memory toml = vm.readFile(r.config);
        HookSet memory h = _honestHooks(toml);
        r.permit = new SignIssuerPermit()
            .run(address(g.keeper), r.config, h.ssamm, h.varq, h.ssammSalt, h.varqSalt, block.timestamp + 1 days);
        r.params = Deploy.resolveAdmissionCurrency(toml, block.chainid, g.metaVifi, h.ssamm, h.varq);
        r.genesisRate = Deploy.resolveZkOracle(toml).genesisRate;
        r.typedData = vm.readFile(typedPath);
    }

    /// @dev The typed data is what the Issuer's wallet signs, and Permit2 checks the digest of the same fields:
    /// the two hash alike, the permit records that digest, and nothing is signed.
    function test_signIssuerPermit_typedDataHashesToTheDigestAndNothingIsSigned() public {
        IssuerRun memory r = _runSignIssuerPermit("SIGNPERMIT1");
        assertEq(r.params.issuer, deployer, "the Issuer is an account whose key the test holds");
        bytes32 digest = Deploy.issuerPermitDigest(g.keeper, r.params, r.genesisRate, r.permit);

        assertEq(vm.eip712HashTypedData(r.typedData), digest, "the wallet signs the digest Permit2 checks");
        string memory permitJson = vm.readFile(r.permitPath);
        assertEq(vm.parseJsonBytes32(permitJson, ".digest"), digest, "the permit records the same digest");
        assertEq(vm.parseJsonBytes(permitJson, ".signature").length, 0, "the file holds no signature");
        assertEq(r.permit.signature.length, 0, "and the script returns none");

        assertEq(vm.parseJsonString(r.typedData, ".primaryType"), "PermitBatchWitnessTransferFrom", "primary type");
        assertEq(vm.parseJsonString(r.typedData, ".domain.name"), "Permit2", "domain name");
        assertEq(vm.parseJsonUint(r.typedData, ".domain.chainId"), block.chainid, "domain chain");
        assertEq(vm.parseJsonAddress(r.typedData, ".domain.verifyingContract"), Addresses.PERMIT2, "domain contract");
        assertEq(vm.parseJsonAddress(r.typedData, ".message.spender"), address(g.keeper), "spender is the keeper");
        assertEq(vm.parseJsonAddress(r.typedData, ".message.permitted[0].token"), address(usdc), "USDC first");
        assertEq(vm.parseJsonAddress(r.typedData, ".message.permitted[1].token"), r.params.rwaFiat, "seed second");
        assertEq(vm.parseJsonUint(r.typedData, ".message.permitted[0].amount"), r.permit.usdcAmount, "stake cap");
        assertEq(vm.parseJsonUint(r.typedData, ".message.permitted[1].amount"), r.permit.rwaAmount, "seed cap");
        assertEq(vm.parseJsonUint(r.typedData, ".message.nonce"), r.permit.nonce, "nonce");
        assertEq(vm.parseJsonUint(r.typedData, ".message.deadline"), r.permit.deadline, "deadline");
        assertEq(vm.parseJsonUint(r.typedData, ".message.witness.genesisRate"), r.genesisRate, "genesis rate");
        assertEq(vm.parseJsonAddress(r.typedData, ".message.witness.params.issuer"), deployer, "witness Issuer");
    }

    /// @dev The Issuer signs the typed data with its own key and the operator pastes the signature into the permit.
    /// The file then passes the checks `propose-currency-admission` runs. Before the paste it does not.
    function test_signIssuerPermit_aSignatureOverTheTypedDataPassesTheAdmissionChecks() public {
        IssuerRun memory r = _runSignIssuerPermit("SIGNPERMIT2");
        MockFiat fiat = MockFiat(r.params.rwaFiat);
        uint256 stake = GenesisMath.issuerUsdc(r.params.provision);
        fiat.mint(deployer, r.permit.rwaAmount);
        usdc.mint(deployer, stake);
        vm.startPrank(deployer);
        fiat.approve(Addresses.PERMIT2, r.permit.rwaAmount);
        IERC20(address(usdc)).approve(Addresses.PERMIT2, stake);
        vm.stopPrank();

        IssuerPermitFileWrapper files = new IssuerPermitFileWrapper();
        vm.expectRevert(bytes("issuer permit signature: run sign-issuer-permit"));
        permitCheck.check(g.keeper, r.params, r.genesisRate, files.read(r.permitPath), r.permit.rwaAmount, 0);

        (uint8 v, bytes32 sr, bytes32 ss) = vm.sign(deployerKey, vm.eip712HashTypedData(r.typedData));
        vm.writeJson(string.concat('"', vm.toString(abi.encodePacked(sr, ss, v)), '"'), r.permitPath, ".signature");
        VifiKeeper.IssuerPermit memory signed = files.read(r.permitPath);
        assertEq(signed.signature.length, 65, "a pasted wallet signature is 65 bytes");
        assertEq(signed.deadline, r.permit.deadline, "and the rest of the permit is as written");
        permitCheck.check(g.keeper, r.params, r.genesisRate, signed, r.permit.rwaAmount, 0);
    }

    /// @dev A signature by another key over the same typed data is refused.
    function test_signIssuerPermit_aSignatureFromAnotherKeyIsRefused() public {
        IssuerRun memory r = _runSignIssuerPermit("SIGNPERMIT3");
        MockFiat fiat = MockFiat(r.params.rwaFiat);
        uint256 stake = GenesisMath.issuerUsdc(r.params.provision);
        fiat.mint(deployer, r.permit.rwaAmount);
        usdc.mint(deployer, stake);
        vm.startPrank(deployer);
        fiat.approve(Addresses.PERMIT2, r.permit.rwaAmount);
        IERC20(address(usdc)).approve(Addresses.PERMIT2, stake);
        vm.stopPrank();

        (, uint256 otherKey) = makeAddrAndKey("another signer");
        (uint8 v, bytes32 sr, bytes32 ss) = vm.sign(otherKey, vm.eip712HashTypedData(r.typedData));
        r.permit.signature = abi.encodePacked(sr, ss, v);
        vm.expectRevert(bytes("issuer permit signature: run sign-issuer-permit"));
        permitCheck.check(g.keeper, r.params, r.genesisRate, r.permit, r.permit.rwaAmount, 0);
    }

    function test_signIssuerPermit_refusesALookAlikeSsammHook() public {
        string memory path = "config/ngn.config.toml";
        HookSet memory h = _honestHooks(vm.readFile(path));
        address fake = _lookAlike(h, Deploy.SSAMM_HOOK_FLAGS, "look-alike ssamm");
        SignIssuerPermit script = _signIssuerScript(path);
        vm.expectRevert(bytes("ssamm hook proxy"));
        script.run(address(g.keeper), path, fake, h.varq, h.ssammSalt, h.varqSalt, block.timestamp + 1 days);
    }

    function test_signIssuerPermit_refusesALookAlikeVarqHook() public {
        string memory path = "config/ngn.config.toml";
        HookSet memory h = _honestHooks(vm.readFile(path));
        address fake = _lookAlike(h, Deploy.VARQ_HOOK_FLAGS, "look-alike varq");
        SignIssuerPermit script = _signIssuerScript(path);
        vm.expectRevert(bytes("varq hook proxy"));
        script.run(address(g.keeper), path, h.ssamm, fake, h.ssammSalt, h.varqSalt, block.timestamp + 1 days);
    }

    /// @dev A first-party hook the salt did not produce is refused too: the Issuer cannot sign an
    /// address on the strength of the code at it alone.
    function test_signIssuerPermit_refusesASaltThatDoesNotMatchTheAddresses() public {
        string memory path = "config/ngn.config.toml";
        HookSet memory h = _honestHooks(vm.readFile(path));
        SignIssuerPermit script = _signIssuerScript(path);
        vm.expectRevert(bytes("ssamm hook address"));
        script.run(address(g.keeper), path, h.ssamm, h.varq, h.ssammSalt + 1, h.varqSalt, block.timestamp + 1 days);
        vm.expectRevert(bytes("varq hook address"));
        script.run(address(g.keeper), path, h.ssamm, h.varq, h.ssammSalt, h.varqSalt + 1, block.timestamp + 1 days);
    }

    /// @dev A proxy the beacon deployed while it ran another logic sits at the recomputed address and holds
    /// whatever that logic stored. The beacon is back on this build's logic when the checks run.
    function _staleSsammProxy(string memory toml) internal returns (address stale, uint256 salt) {
        uint256 a = Deploy.resolveAdmissionCurrency(toml, block.chainid, g.metaVifi, address(0), address(0)).ssammA;
        uint256 tau = Deploy.resolveCommitmentLock(toml);
        address current = g.ssammBeacon.implementation();
        address other = address(uint160(uint256(keccak256("other logic")) << 14) | Deploy.SSAMM_HOOK_FLAGS);
        deployCodeTo(
            "test/utils/BeaconHookMocks.sol:MockSsammFlagsLogic",
            abi.encode(address(g.metaVifi), DataTypes.UpgradeKind.ssAMMHook),
            other
        );

        vm.prank(address(g.upgradeTimelock));
        g.ssammBeacon.upgradeTo(other);
        (, salt) = Deploy.minessAMMHook(g.ssammBeacon, a, tau, 0);
        stale = g.ssammBeacon.deploy(bytes32(salt), Deploy.ssammConfig(a, tau));
        vm.prank(address(g.upgradeTimelock));
        g.ssammBeacon.upgradeTo(current);
    }

    function test_admission_mineSkipsAProxyThatHoldsOtherParameters() public {
        string memory toml = vm.readFile("config/ngn.config.toml");
        (address stale, uint256 staleSalt) = _staleSsammProxy(toml);

        HookSet memory h = _honestHooks(toml);

        assertNotEq(h.ssamm, stale, "the stale proxy is passed over");
        assertGt(h.ssammSalt, staleSalt, "at a later salt");
        assertEq(ssAMMHook(h.ssamm).amplification(), h.a, "the one it finds holds the amplification");
        assertEq(ssAMMHook(h.ssamm).commitmentLock(), h.tau, "and the lock");
    }

    function test_checkAdmissionHooks_refusesAProxyThatHoldsOtherParameters() public {
        string memory toml = vm.readFile("config/ngn.config.toml");
        (address stale, uint256 staleSalt) = _staleSsammProxy(toml);
        HookSet memory h = _honestHooks(toml);
        HookCheckWrapper hooks = new HookCheckWrapper();

        vm.expectRevert(bytes("ssamm hook params"));
        hooks.check(stale, h.varq, h.a, h.tau, staleSalt, h.varqSalt, g.metaVifi);
    }

    /// @dev The v4 permission bits an address carries
    function _bits(address account) internal pure returns (uint160) {
        return uint160(account) & Hooks.ALL_HOOK_MASK;
    }

    /// @dev Upgrades `beacon` to a mock logic of its own kind and permission bits, which is not this build's.
    function _runOtherLogic(HookBeacon beacon, string memory mock) internal {
        (DataTypes.UpgradeKind kind,, address logic) = IUpgradeId(beacon.implementation()).upgradeId();
        address other = address(uint160(uint256(keccak256("other logic")) << 14) | _bits(logic));
        deployCodeTo(mock, abi.encode(address(g.metaVifi), kind), other);
        vm.prank(address(g.upgradeTimelock));
        beacon.upgradeTo(other);
    }

    function test_checkAdmissionHooks_refusesSsammLogicOfAnotherBuild() public {
        HookSet memory h = _honestHooks(vm.readFile("config/ngn.config.toml"));
        _runOtherLogic(g.ssammBeacon, "test/utils/BeaconHookMocks.sol:MockSsammFlagsLogic");
        HookCheckWrapper hooks = new HookCheckWrapper();

        vm.expectRevert(bytes("ssamm logic code"));
        hooks.check(h.ssamm, h.varq, h.a, h.tau, h.ssammSalt, h.varqSalt, g.metaVifi);
    }

    /// @dev The factory's beacon built from another source. Its code is put at the live beacon's address, which
    /// keeps the beacon's storage.
    function test_checkAdmissionHooks_refusesASsammBeaconOfAnotherBuild() public {
        HookSet memory h = _honestHooks(vm.readFile("config/ngn.config.toml"));
        HookBeacon beacon = g.ssammBeacon;
        OtherBuildBeacon other = new OtherBuildBeacon(
            address(g.metaVifi),
            DataTypes.UpgradeKind.ssAMMHook,
            _bits(beacon.implementation()),
            beacon.implementation()
        );
        vm.etch(address(beacon), address(other).code);
        HookCheckWrapper hooks = new HookCheckWrapper();

        vm.expectRevert(bytes("ssamm beacon code"));
        hooks.check(h.ssamm, h.varq, h.a, h.tau, h.ssammSalt, h.varqSalt, g.metaVifi);
    }

    function test_checkAdmissionHooks_refusesVarqLogicOfAnotherBuild() public {
        HookSet memory h = _honestHooks(vm.readFile("config/ngn.config.toml"));
        _runOtherLogic(g.varqBeacon, "test/utils/BeaconHookMocks.sol:MockVarqFlagsLogic");
        HookCheckWrapper hooks = new HookCheckWrapper();

        vm.expectRevert(bytes("varq logic code"));
        hooks.check(h.ssamm, h.varq, h.a, h.tau, h.ssammSalt, h.varqSalt, g.metaVifi);
    }

    /// @dev `refusesASsammBeaconOfAnotherBuild` for the VARQ beacon.
    function test_checkAdmissionHooks_refusesAVarqBeaconOfAnotherBuild() public {
        HookSet memory h = _honestHooks(vm.readFile("config/ngn.config.toml"));
        HookBeacon beacon = g.varqBeacon;
        OtherBuildBeacon other = new OtherBuildBeacon(
            address(g.metaVifi), DataTypes.UpgradeKind.VARQHook, _bits(beacon.implementation()), beacon.implementation()
        );
        vm.etch(address(beacon), address(other).code);
        HookCheckWrapper hooks = new HookCheckWrapper();

        vm.expectRevert(bytes("varq beacon code"));
        hooks.check(h.ssamm, h.varq, h.a, h.tau, h.ssammSalt, h.varqSalt, g.metaVifi);
    }

    /// @dev The Curator's proposal refuses a look-alike that reports the honest getters.
    function test_checkAdmissionHooks_refusesALookAlikeSsammThatReportsTheHonestGetters() public {
        HookSet memory h = _honestHooks(vm.readFile("config/ngn.config.toml"));
        address fake = _lookAlike(h, Deploy.SSAMM_HOOK_FLAGS, "look-alike ssamm");
        HookCheckWrapper hooks = new HookCheckWrapper();
        vm.expectRevert(bytes("ssamm hook proxy"));
        hooks.check(fake, h.varq, h.a, h.tau, h.ssammSalt, h.varqSalt, g.metaVifi);
    }

    function test_checkAdmissionHooks_refusesALookAlikeVarqThatReportsTheHonestGetters() public {
        HookSet memory h = _honestHooks(vm.readFile("config/ngn.config.toml"));
        address fake = _lookAlike(h, Deploy.VARQ_HOOK_FLAGS, "look-alike varq");
        HookCheckWrapper hooks = new HookCheckWrapper();
        vm.expectRevert(bytes("varq hook proxy"));
        hooks.check(h.ssamm, fake, h.a, h.tau, h.ssammSalt, h.varqSalt, g.metaVifi);
    }

    function test_admission_delayedCuratorSchedulesThenCreatesAtomically() public {
        address delayed = makeAddr("delayed curator admission");
        uint64 curatorRole = g.governance.CURATOR_ROLE();
        vm.prank(ownerHolder);
        g.governance.grantRole(curatorRole, delayed, 2 days);
        curator = delayed;
        (bytes32 id,) = _admit("config/ngn.config.toml");
        assertGt(g.metaVifi.navLP(id), 0, "created after the scheduled calls");
    }

    /// @dev The Owner grants a second Curator with a delay; the helper selects scheduling.
    function test_curatorDelay_selectsADelayedCurator() public {
        CuratorCheckWrapper w = new CuratorCheckWrapper();
        address delayed = makeAddr("delayed curator");
        uint64 curatorRole = g.governance.CURATOR_ROLE();
        vm.prank(ownerHolder);
        g.governance.grantRole(curatorRole, delayed, 2 days);
        SafeBatch.Call[] memory calls = _oneGateCall();
        assertEq(w.curatorDelay(g.governance, delayed, calls), 2 days, "schedule path");
    }

    function test_curatorDelay_refusesANonCurator() public {
        CuratorCheckWrapper w = new CuratorCheckWrapper();
        vm.expectRevert(bytes("curator has no permission"));
        w.curatorDelay(g.governance, makeAddr("stranger"), _oneGateCall());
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

    function test_proofRequestCall_delayedRebind() public {
        (bytes32 id,) = _admit("config/ngn.config.toml");
        address delayed = makeAddr("delayed rebind curator");
        uint64 curatorRole = g.governance.CURATOR_ROLE();
        vm.prank(ownerHolder);
        g.governance.grantRole(curatorRole, delayed, 2 days);
        SafeBatch.Call[] memory calls = _changedProofRequest(id);
        _runCalls(delayed, Deploy.scheduleCalls(g.governance, calls));
        vm.warp(block.timestamp + 2 days);
        _runCalls(delayed, Deploy.executeCalls(g.governance, calls));
        (,, bytes32 hash) = IOracleZk(g.oracleGate.zk()).proofRequests(id);
        assertEq(hash, keccak256("changed proof request"), "the delayed rebind replaced the request");
    }

    function test_curatorSimulation_runsDirectRebind() public {
        (bytes32 id,) = _admit("config/ngn.config.toml");
        SafeBatch.Call[] memory calls = _changedProofRequest(id);
        new CuratorSimulationWrapper().simulate(g.governance, curator, calls, 0);
        (,, bytes32 hash) = IOracleZk(g.oracleGate.zk()).proofRequests(id);
        assertEq(hash, keccak256("changed proof request"), "direct rebind was simulated");
    }

    function test_curatorSimulation_runsDelayedRebindAndRestoresTime() public {
        (bytes32 id,) = _admit("config/ngn.config.toml");
        address delayed = makeAddr("delayed simulation curator");
        uint64 curatorRole = g.governance.CURATOR_ROLE();
        vm.prank(ownerHolder);
        g.governance.grantRole(curatorRole, delayed, 2 days);
        SafeBatch.Call[] memory calls = _changedProofRequest(id);
        uint32 delay = Deploy.curatorDelay(g.governance, delayed, calls);
        uint256 beforeSimulation = block.timestamp;
        new CuratorSimulationWrapper().simulate(g.governance, delayed, calls, delay);
        (,, bytes32 hash) = IOracleZk(g.oracleGate.zk()).proofRequests(id);
        assertEq(hash, keccak256("changed proof request"), "delayed rebind was simulated");
        assertEq(block.timestamp, beforeSimulation, "script timestamp restored");
    }

    function test_proofRequestCall_refusesEarlyExecute() public {
        (address delayed, SafeBatch.Call[] memory calls) = _scheduledRebind();
        SafeBatch.Call[] memory execute = Deploy.executeCalls(g.governance, calls);
        assertFalse(_tryCall(delayed, execute[0]), "early execution");
    }

    function test_proofRequestCall_refusesExpiredOperation() public {
        (address delayed, SafeBatch.Call[] memory calls) = _scheduledRebind();
        vm.warp(block.timestamp + 2 days + g.governance.expiration() + 1);
        SafeBatch.Call[] memory execute = Deploy.executeCalls(g.governance, calls);
        assertFalse(_tryCall(delayed, execute[0]), "expired execution");
    }

    function test_proofRequestCall_refusesDifferentSafe() public {
        (, SafeBatch.Call[] memory calls) = _scheduledRebind();
        address other = makeAddr("other safe");
        uint64 curatorRole = g.governance.CURATOR_ROLE();
        vm.prank(ownerHolder);
        g.governance.grantRole(curatorRole, other, 2 days);
        vm.warp(block.timestamp + 2 days);
        bytes32 otherOperation = g.governance.hashOperation(other, calls[0].to, calls[0].data);
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerNotScheduled.selector, otherOperation));
        g.governance.execute(calls[0].to, calls[0].data);
    }

    function test_proofRequestCall_refusesChangedCalldata() public {
        (address delayed,) = _scheduledRebind();
        (, DataTypes.RateProofRequestParams memory request) =
            Deploy.resolveProofRequest(vm.readFile("config/ngn.config.toml"));
        request.parametersHash = keccak256("changed");
        SafeBatch.Call[] memory changed = Deploy.proofRequestCall(g.oracleGate, keccak256("NGN"), request);
        vm.warp(block.timestamp + 2 days);
        bytes32 changedOperation = g.governance.hashOperation(delayed, changed[0].to, changed[0].data);
        vm.prank(delayed);
        vm.expectRevert(abi.encodeWithSelector(IAccessManager.AccessManagerNotScheduled.selector, changedOperation));
        g.governance.execute(changed[0].to, changed[0].data);
    }

    function test_proofRequestCall_guardianCancels() public {
        (address delayed, SafeBatch.Call[] memory calls) = _scheduledRebind();
        vm.prank(guardian);
        g.governance.cancel(delayed, calls[0].to, calls[0].data);
        vm.warp(block.timestamp + 2 days);
        SafeBatch.Call[] memory execute = Deploy.executeCalls(g.governance, calls);
        assertFalse(_tryCall(delayed, execute[0]), "cancelled operation");
    }

    function _scheduledRebind() internal returns (address delayed, SafeBatch.Call[] memory calls) {
        _admit("config/ngn.config.toml");
        delayed = makeAddr("delayed rebind curator");
        uint64 curatorRole = g.governance.CURATOR_ROLE();
        vm.prank(ownerHolder);
        g.governance.grantRole(curatorRole, delayed, 2 days);
        (, DataTypes.RateProofRequestParams memory request) =
            Deploy.resolveProofRequest(vm.readFile("config/ngn.config.toml"));
        calls = Deploy.proofRequestCall(g.oracleGate, keccak256("NGN"), request);
        assertEq(Deploy.curatorDelay(g.governance, delayed, calls), 2 days, "delayed rebind");
        _runCalls(delayed, Deploy.scheduleCalls(g.governance, calls));
    }

    function _changedProofRequest(bytes32 id) internal view returns (SafeBatch.Call[] memory calls) {
        (, DataTypes.RateProofRequestParams memory request) =
            Deploy.resolveProofRequest(vm.readFile("config/ngn.config.toml"));
        request.parametersHash = keccak256("changed proof request");
        return Deploy.proofRequestCall(g.oracleGate, id, request);
    }

    function _tryCall(address sender, SafeBatch.Call memory call_) internal returns (bool ok) {
        vm.prank(sender);
        (ok,) = call_.to.call{value: call_.value}(call_.data);
    }

    function _oneGateCall() internal view returns (SafeBatch.Call[] memory calls) {
        DataTypes.RateProofRequestParams memory request = DataTypes.RateProofRequestParams({
            verifier: address(1),
            dateFormat: DataTypes.SourceDateFormat.MonthNameDayYear,
            maxSourceAge: 7 days,
            trustedUrlPrefix: "https://",
            parametersHash: bytes32(0)
        });
        calls = Deploy.proofRequestCall(g.oracleGate, keccak256("NGN"), request);
    }

    function _runCalls(address sender, SafeBatch.Call[] memory calls) internal {
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(sender);
            (bool ok,) = calls[i].to.call{value: calls[i].value}(calls[i].data);
            assertTrue(ok, "Curator call succeeds");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              The Issuer's seed permit               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A currency's params with real hooks and a funded, Permit2-approved Issuer, as they
    /// stand when `propose-currency-admission` checks the permit.
    function _signedNgn(uint32 delay)
        internal
        returns (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed)
    {
        string memory toml = vm.readFile("config/ngn.config.toml");
        MockFiat fiat = new MockFiat("cNGN", "cNGN", 6);
        p = Deploy.resolveAdmissionCurrency(toml, block.chainid, g.metaVifi, address(0), address(0));
        p.rwaFiat = address(fiat);
        p.issuer = deployer;
        p.ssammHook = makeAddr("ssamm hook");
        p.varqHook = makeAddr("varq hook");
        seed = Deploy.previewSeedRwaAmount(p, _ngnRate());
        uint256 stake = GenesisMath.issuerUsdc(p.provision);
        fiat.mint(deployer, seed);
        usdc.mint(deployer, stake);
        vm.startPrank(deployer);
        fiat.approve(Addresses.PERMIT2, seed);
        IERC20(address(usdc)).approve(Addresses.PERMIT2, stake);
        vm.stopPrank();
        permit = _signIssuerPermit(p, _ngnRate(), stake, seed, delay);
    }

    /// @dev The NGN file's `genesis_rate`, which the admission batch registers on the gate.
    function _ngnRate() internal view returns (uint256) {
        return Deploy.resolveZkOracle(vm.readFile("config/ngn.config.toml")).genesisRate;
    }

    function test_checkIssuerPermit_acceptsTheIssuersSignature() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    /// @dev Permit2 also takes an EOA's 64-byte EIP-2098 signature, so the proposal must too.
    function test_checkIssuerPermit_acceptsACompactSignature() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        (bytes32 r, bytes32 vs) =
            vm.signCompact(deployerKey, Deploy.issuerPermitDigest(g.keeper, p, _ngnRate(), permit));
        permit.signature = abi.encodePacked(r, vs);
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    /// @dev The Issuer signs the genesis rate as well: a batch that registers the gate at a lower
    /// rate fits the cap with a smaller seed, but opens the currency at a price the Issuer never saw.
    function test_checkIssuerPermit_refusesASignatureOverAnotherRate() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        vm.expectRevert(bytes("issuer permit signature: run sign-issuer-permit"));
        permitCheck.check(g.keeper, p, 100e18, permit, seed, 0);
    }

    function test_checkIssuerPermit_refusesWithoutThePermit2Approval() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        vm.prank(deployer);
        MockFiat(p.rwaFiat).approve(Addresses.PERMIT2, seed - 1);
        vm.expectRevert(bytes("issuer approval: run approve-issuer"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    function test_checkIssuerPermit_refusesACapBelowTheSeed() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        permit.rwaAmount = seed - 1;
        vm.expectRevert(bytes("issuer permit below the seed: run sign-issuer-permit"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    /// @dev The USDC stake is the second leg of the one signature: each of its checks is
    /// refused by name before a batch is written.
    function test_checkIssuerPermit_refusesACapBelowTheUsdcStake() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        permit.usdcAmount = GenesisMath.issuerUsdc(p.provision) - 1;
        vm.expectRevert(bytes("issuer permit below the USDC stake: run sign-issuer-permit"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    /// @dev One token would need one allowance for both amounts, and `approve-issuer` sets one.
    function test_checkIssuerPermit_refusesAUsdcRwaFiatLeg() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        p.rwaFiat = address(usdc);
        vm.expectRevert(bytes("rwaFiat is the core USDC"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    function test_checkIssuerPermit_refusesAnIssuerShortOfTheSeed() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        vm.prank(deployer);
        MockFiat(p.rwaFiat).transfer(makeAddr("elsewhere"), 1);
        vm.expectRevert(bytes("issuer rwa balance: run approve-issuer"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    function test_checkIssuerPermit_refusesWithoutTheUsdcApproval() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        vm.prank(deployer);
        IERC20(address(usdc)).approve(Addresses.PERMIT2, GenesisMath.issuerUsdc(p.provision) - 1);
        vm.expectRevert(bytes("issuer USDC approval: run approve-issuer"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    function test_checkIssuerPermit_refusesAnIssuerShortOfTheUsdcStake() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        vm.prank(deployer);
        IERC20(address(usdc)).transfer(makeAddr("elsewhere"), 1);
        vm.expectRevert(bytes("issuer USDC balance: run approve-issuer"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    /// @dev A delayed Curator redeems the permit only after the delay: one signed for less is
    /// refused before the schedule batch is written, not when the execute batch fails.
    function test_checkIssuerPermit_refusesADeadlineInsideTheCuratorDelay() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        vm.expectRevert(bytes("issuer permit expires before admission: re-sign it later-dated"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 2 days);
    }

    /// @dev Any field changed after the Issuer signed, here the premium, voids the signature.
    function test_checkIssuerPermit_refusesASignatureOverOtherParams() public {
        (ViFiFactory.CurrencyParams memory p, VifiKeeper.IssuerPermit memory permit, uint256 seed) = _signedNgn(0);
        p.premium += 1;
        vm.expectRevert(bytes("issuer permit signature: run sign-issuer-permit"));
        permitCheck.check(g.keeper, p, _ngnRate(), permit, seed, 0);
    }

    /// @dev Once admission has redeemed the permit, its nonce is spent: a proposal rerun on the
    /// same file is refused by name.
    function test_checkIssuerPermit_refusesASpentNonce() public {
        (, uint256 approved) = _admit("config/ngn.config.toml");
        // Admission spent both Permit2 allowances too; restore them so the nonce is what refuses.
        uint256 stake = GenesisMath.issuerUsdc(lastParams.provision);
        MockFiat(lastParams.rwaFiat).mint(deployer, approved);
        usdc.mint(deployer, stake);
        vm.startPrank(deployer);
        MockFiat(lastParams.rwaFiat).approve(Addresses.PERMIT2, approved);
        IERC20(address(usdc)).approve(Addresses.PERMIT2, stake);
        vm.stopPrank();
        vm.expectRevert(bytes("issuer permit nonce spent: run sign-issuer-permit"));
        permitCheck.check(g.keeper, lastParams, _ngnRate(), lastPermit, approved, 0);
    }

    /// @dev Permit2 outlives a genesis: after a redeploy on the same chain, the new keeper's
    /// permit for a currency the old keeper already seeded is not refused as spent.
    function test_issuerPermitNonce_isFreshForANewKeeper() public {
        _admit("config/ngn.config.toml");
        VifiKeeper next = VifiKeeper(makeAddr("next keeper"));
        uint256 nonce = Deploy.issuerPermitNonce(next, lastParams.currencyName, block.chainid);
        assertNotEq(nonce, lastPermit.nonce, "a new keeper signs under another nonce");
        uint256 bitmap = ISignatureTransfer(Addresses.PERMIT2).nonceBitmap(lastParams.issuer, nonce >> 8);
        assertEq(bitmap & (1 << (nonce & 0xff)), 0, "and that nonce is unspent");
    }

    function test_issuerPermitFile_emptySignatureRoundTrips() public {
        IssuerPermitFileWrapper files = new IssuerPermitFileWrapper();
        VifiKeeper.IssuerPermit memory permit =
            VifiKeeper.IssuerPermit({usdcAmount: 1, rwaAmount: 2, nonce: 3, deadline: 4, signature: ""});
        assertEq(files.read(files.write(permit)).signature.length, 0, "an unsigned permit reads back empty");
    }

    function test_issuerPermitFile_roundTrips() public {
        IssuerPermitFileWrapper files = new IssuerPermitFileWrapper();
        VifiKeeper.IssuerPermit memory permit = VifiKeeper.IssuerPermit({
            usdcAmount: 10_000e6,
            rwaAmount: 13_954_500e6,
            nonce: type(uint256).max - 5,
            deadline: 1_900_000_000,
            signature: hex"aabbcc"
        });
        VifiKeeper.IssuerPermit memory back = files.read(files.write(permit));
        assertEq(back.usdcAmount, permit.usdcAmount, "USDC cap");
        assertEq(back.rwaAmount, permit.rwaAmount, "seed cap");
        assertEq(back.nonce, permit.nonce, "a full-width nonce survives JSON");
        assertEq(back.deadline, permit.deadline, "deadline");
        assertEq(back.signature, permit.signature, "signature");
    }
}
