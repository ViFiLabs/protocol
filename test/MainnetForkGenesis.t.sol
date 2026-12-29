// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {console} from "@forge-std/console.sol";
import {VmSafe} from "@forge-std/Vm.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {vpAMMHook} from "src/hooks/vpAMMHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev A contract with code and no logic, standing in for a Safe in the Admin, Owner and Guardian seats:
/// genesis refuses any of them held by an address with no code.
contract StandInSafe {}

/// @notice The runbook's mainnet path on a Base mainnet fork: `Deploy.genesis` over the shipped
/// `config.toml` and the real third-party contracts, the Owner's and Admin's role-delay step, the LP's
/// float, the Issuer's approvals and Permit2 permit, and the Curator's delayed admission of NGN from
/// `config/ngn.config.toml`, then the `verify-genesis` checks that Solidity can run.
/// @dev THE SHIPPED CONFIG CANNOT RUN THIS ALONE, AND THE TEST SUPPLIES THE REST IN CODE. `[governance.8453]`
/// holds five zero addresses on purpose (the Safes do not exist yet) and the NGN `issuer` is a placeholder, so
/// the five role holders and the Issuer are stand-ins made here. Nothing else is overridden: the USDC, the
/// PoolManager, Permit2, the Reclaim verifier and the cNGN are the pinned `Addresses` constants, every other
/// value comes from the shipped files, and the two delays are the ruled ones.
/// @dev THE LEGS ARE `deal`T, NOT MINTED. The Issuer's cNGN and USDC and the LP's USDC are written straight
/// into the real tokens' balance slots, since no key of ours can mint either.
contract MainnetForkGenesisTest is Test {
    string internal constant CONFIG = "config.toml";
    string internal constant NGN_CONFIG = "config/ngn.config.toml";

    /// @dev The mainnet Curator delay, `config.toml`: the admission timelock and the Guardian's veto window.
    uint32 internal constant CURATOR_DELAY = 1 days;
    /// @dev The mainnet role grant delay. It equals the Curator's delay, the least `config.toml` advises (the effective
    /// Curator timelock is at most the role grant delay).
    uint32 internal constant GRANT_DELAY = 1 days;
    /// @dev OpenZeppelin's minimum setback, which every role grant delay change waits out.
    uint256 internal constant MIN_SETBACK = 5 days;

    /// @dev The float for one currency. The provision draws 90,000 USDC from it, and the vault's entry fee and the
    /// core's buffer floor leave less than the deposit drawable, so 100,000 is the round figure above 90,000.
    uint256 internal constant FLOAT = 100_000e6;
    /// @dev The NGN provision and its split, USDC 6 dp (`script/README.md`): the float pays 90%, the Issuer 10%.
    uint256 internal constant NGN_PROVISION = 100_000e6;
    uint256 internal constant NGN_FLOAT_LEG = 90_000e6;
    uint256 internal constant NGN_ISSUER_STAKE = 10_000e6;
    /// @dev The Issuer's cNGN seed at the file's `genesis_rate` and premium, 6 dp: 0.1 * 100,000 * (1,329 + 66.45).
    uint256 internal constant NGN_SEED = 13_954_500e6;

    /// @dev The five roles, in the order of `_holders()`.
    uint256 internal constant ROLE_COUNT = 5;

    address internal deployKey = makeAddr("deploy key");
    address internal admin;
    address internal owner;
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal guardian;
    address internal lp = makeAddr("lp");
    address internal issuer;
    uint256 internal issuerKey;

    Deploy.Genesis internal g;

    /// @dev Role membership as the governance's own events leave it, folded from the recorded logs.
    mapping(uint64 role => mapping(address account => bool member)) internal replayedMember;
    mapping(uint64 role => uint256 count) internal replayedCount;

    /// @dev Everything one admission needs, resolved the way `propose-currency-admission` resolves it.
    struct Admission {
        ViFiFactory.CurrencyParams p;
        Deploy.ZkOracleParams oracle;
        DataTypes.RateProofRequestParams request;
        VifiKeeper.IssuerPermit permit;
        uint256 stake;
        uint256 seed;
        uint32 delay;
    }

    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE"), Addresses.FORK_BLOCK);
        assertEq(block.chainid, Addresses.BASE, "a Base mainnet fork");
        (issuer, issuerKey) = makeAddrAndKey("issuer");
        admin = address(new StandInSafe());
        owner = address(new StandInSafe());
        guardian = address(new StandInSafe());

        // Genesis as `DeployVifi` runs it: every guard first, then the one call, signed by a key that holds
        // no role afterwards.
        Deploy.GenesisParams memory p = _genesisParams();
        Deploy.checkGovernanceCode(p.appointment);
        Deploy.checkDeployerIsNotHolder(p.appointment, deployKey);
        Deploy.checkRentedInfra();
        Deploy.checkLibraryLinks();

        vm.recordLogs();
        vm.startPrank(deployKey);
        g = Deploy.genesis(p, deployKey);
        vm.stopPrank();
        _replayRoleEvents(vm.getRecordedLogs());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Genesis                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What `DeployVifi._resolve` resolves, with the appointment replaced by the stand-ins.
    function _genesisParams() internal view returns (Deploy.GenesisParams memory p) {
        string memory config = vm.readFile(CONFIG);
        Deploy.NetworkConfig memory network = Deploy.networkConfig(block.chainid);
        p.usdc = Deploy.resolve(network.usdc, address(0), "usdc");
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

    /// @dev The five seats and the stand-in in each, in `ROLE_COUNT` order.
    function _holders() internal view returns (address[5] memory holders, uint64[5] memory roles) {
        holders = [admin, owner, curator, allocator, guardian];
        roles = [
            g.governance.ADMIN_ROLE(),
            g.governance.OWNER_ROLE(),
            g.governance.CURATOR_ROLE(),
            g.governance.ALLOCATOR_ROLE(),
            g.governance.GUARDIAN_ROLE()
        ];
    }

    /// @dev The shipped table is the zero placeholder, and a deploy against it stops by name before anything is sent.
    function test_mainnetFork_shippedGovernanceTableIsRefused() public {
        vm.expectRevert(bytes("governance: zero holder"));
        Deploy.resolveGovernance(vm.readFile(CONFIG), block.chainid);
    }

    /// @dev The shipped NGN table names the pinned cNGN and a placeholder Issuer, which the stand-in replaces.
    function test_mainnetFork_shippedNgnTableNamesThePinnedCngn() public view {
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveAdmissionCurrency(vm.readFile(NGN_CONFIG), block.chainid, g.metaVifi, address(0), address(0));
        assertEq(p.rwaFiat, Addresses.CNGN, "the rwaFiat is the pinned cNGN");
        assertEq(p.rateSource, address(g.oracleGate), "the rate source is the genesis gate");
        assertTrue(p.issuer != address(0), "the placeholder Issuer is set");
        assertTrue(p.issuer != issuer, "and it is not the stand-in");
        assertEq(IERC20Metadata(p.rwaFiat).decimals(), 6, "cNGN is 6 dp");
    }

    function test_mainnetFork_genesis_seatsTheStandInsAndNobodyElse() public view {
        (address[5] memory holders, uint64[5] memory roles) = _holders();
        for (uint256 i = 0; i < ROLE_COUNT; i++) {
            (bool seated, uint32 executionDelay) = g.governance.hasRole(roles[i], holders[i]);
            assertTrue(seated, "stand-in seated");
            assertEq(executionDelay, 0, "at execution delay 0");
            assertEq(g.governance.getRoleGrantDelay(roles[i]), 0, "and role grant delay 0");
            (bool deployKeySeated,) = g.governance.hasRole(roles[i], deployKey);
            assertFalse(deployKeySeated, "the deploy key stood down");
        }
    }

    function test_mainnetFork_genesis_passesTheVerifyGenesisChecksSolidityCanRun() public view {
        _assertVerifyGenesis();
        // Genesis binds no proof request: the Curator's admission is what binds the first.
        assertFalse(g.oracleGate.isBound(keccak256("NGN")), "no proof request is bound at genesis");
    }

    /// @dev Replaying every `RoleGranted` and `RoleRevoked` the governance emitted from its construction through
    /// the sweep leaves the stand-in alone in each role.
    function test_mainnetFork_genesis_governanceEventsReplayToTheStandIns() public view {
        _assertReplayedHolders();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Role delays                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `propose-set-role-delays` as its Safes run it: the Owner sets the Curator's delay on the live role
    /// and the Admin sets the five role grant delays, which land after the minimum setback.
    function _setRoleDelays() internal {
        SafeBatch.Call[] memory ownerCalls = Deploy.curatorDelayCalls(g.governance, curator, CURATOR_DELAY);
        assertEq(ownerCalls.length, 1, "one Owner call");
        _runCalls(owner, ownerCalls);

        // The script reads the role grant delays after the longest wait, so a pending change is never proposed twice.
        uint256 now_ = vm.getBlockTimestamp();
        uint256 wait = Deploy.grantDelayWait(g.governance);
        assertEq(wait, MIN_SETBACK, "the wait is the minimum setback at genesis");
        vm.warp(now_ + wait);
        SafeBatch.Call[] memory adminCalls = Deploy.grantDelayCalls(g.governance, GRANT_DELAY);
        vm.warp(now_);
        assertEq(adminCalls.length, ROLE_COUNT, "one Admin call per role");
        _runCalls(admin, adminCalls);

        (, uint32 delayNow,,) = g.governance.getAccess(g.governance.CURATOR_ROLE(), curator);
        assertEq(delayNow, CURATOR_DELAY, "the Curator carries the delay at once");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Float and Issuer                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `fund-float`: the LP approves the vault and deposits. The USDC is written into the real token's
    /// balance slot.
    function _fundFloat() internal returns (uint256 shares) {
        deal(Addresses.USDC, lp, FLOAT, true);
        (address asset, uint256 quoted) = Deploy.checkFloatFunding(IERC4626(address(g.vault)), lp, FLOAT);
        assertEq(asset, Addresses.USDC, "the float asset is the pinned USDC");
        vm.startPrank(lp);
        assertTrue(IERC20(asset).approve(address(g.vault), FLOAT), "float approval");
        shares = IERC4626(address(g.vault)).deposit(FLOAT, lp);
        vm.stopPrank();
        assertEq(shares, quoted, "the deposit mints what the quote said");
    }

    /// @dev `approve-issuer`: the Issuer holds its two legs and approves Permit2 for exactly them.
    function _fundAndApproveIssuer(Admission memory a) internal {
        deal(Addresses.USDC, issuer, a.stake, true);
        deal(a.p.rwaFiat, issuer, a.seed, true);
        Deploy.checkIssuerBalance(Addresses.USDC, issuer, a.stake);
        Deploy.checkIssuerBalance(a.p.rwaFiat, issuer, a.seed);
        vm.startPrank(issuer);
        assertTrue(IERC20(Addresses.USDC).approve(Addresses.PERMIT2, a.stake), "USDC approval");
        assertTrue(IERC20(a.p.rwaFiat).approve(Addresses.PERMIT2, a.seed), "cNGN approval");
        vm.stopPrank();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Admission ( NGN )                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Everything before the Curator's batch: the file's values, the Issuer's legs and approvals, both hooks
    /// at mined salts, and the Issuer's signed permit, each checked the way the proposal checks it.
    function _prepareAdmission() internal returns (Admission memory a) {
        string memory toml = vm.readFile(NGN_CONFIG);
        a.oracle = Deploy.resolveZkOracle(toml);
        (, a.request) = Deploy.resolveProofRequest(toml);
        a.p = Deploy.resolveAdmissionCurrency(toml, block.chainid, g.metaVifi, address(0), address(0));
        // The one override the shipped file needs: the Issuer is a placeholder there.
        a.p.issuer = issuer;
        a.stake = GenesisMath.issuerUsdc(a.p.provision);
        a.seed = Deploy.seedAmountAtGenesis(toml, block.chainid);
        assertEq(a.p.provision, NGN_PROVISION, "the file's provision");
        assertEq(a.stake, NGN_ISSUER_STAKE, "the Issuer's stake");
        assertEq(a.seed, NGN_SEED, "the runbook's seed figure");

        _fundAndApproveIssuer(a);
        _deployHooks(a, toml);

        // The delay depends only on the calls' targets and selectors, so the unsigned batch is enough to read it.
        a.delay = Deploy.curatorDelay(
            g.governance, curator, Deploy.admissionCalls(g.oracleGate, g.keeper, a.oracle, a.request, a.p, a.permit)
        );
        assertEq(a.delay, CURATOR_DELAY, "the Curator's batch waits the mainnet delay");

        a.permit = VifiKeeper.IssuerPermit({
            usdcAmount: a.stake,
            rwaAmount: a.seed,
            nonce: Deploy.issuerPermitNonce(g.keeper, a.p.currencyName, block.chainid),
            deadline: block.timestamp + a.delay + 1 days,
            signature: ""
        });
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(issuerKey, Deploy.issuerPermitDigest(g.keeper, a.p, a.oracle.genesisRate, a.permit));
        a.permit.signature = abi.encodePacked(r, s, v);
        Deploy.checkIssuerPermit(g.keeper, a.p, a.oracle.genesisRate, a.permit, a.seed, a.delay);
    }

    /// @dev `deploy-currency-hooks`: both hooks through the CREATE2 proxy at mined salts, then the proposal's checks.
    function _deployHooks(Admission memory a, string memory toml) internal {
        uint256 tau = Deploy.resolveCommitmentLock(toml);
        address pm = address(g.metaVifi.poolManager());
        (, uint256 ssammSalt) = Deploy.minessAMMHook(Addresses.CREATE2_PROXY, address(g.metaVifi), a.p.ssammA, tau, 0);
        a.p.ssammHook = address(Deploy.ssammHookViaProxy(address(g.metaVifi), a.p.ssammA, tau, bytes32(ssammSalt)));
        (, uint256 varqSalt) = Deploy.mineVARQHook(Addresses.CREATE2_PROXY, pm, address(g.metaVifi), Addresses.USDC, 0);
        a.p.varqHook = address(Deploy.varqHookViaProxy(pm, address(g.metaVifi), Addresses.USDC, bytes32(varqSalt)));
        Deploy.checkAdmissionHooks(a.p.ssammHook, a.p.varqHook, a.p.ssammA, tau, ssammSalt, varqSalt, g.metaVifi);
        assertGe(
            g.metaVifi.deployableFloat(), a.p.provision - a.stake, "the float covers the vault leg: run fund-float"
        );
    }

    /// @dev The Curator cannot create the currency, or run any of the batch, before the delay has passed.
    function test_mainnetFork_admission_refusesTheCuratorBeforeTheDelay() public {
        _setRoleDelays();
        _fundFloat();
        Admission memory a = _prepareAdmission();
        SafeBatch.Call[] memory calls =
            Deploy.admissionCalls(g.oracleGate, g.keeper, a.oracle, a.request, a.p, a.permit);

        // A delayed Curator reaches no door directly: each door asks for an immediate permission.
        assertEq(_failedWith(curator, calls[0]), Errors.Oracle__NotAuthorized.selector, "registerCurrency is delayed");
        assertEq(_failedWith(curator, calls[1]), Errors.Oracle__NotAuthorized.selector, "bindProofRequest is delayed");
        assertEq(_failedWith(curator, calls[2]), Errors.Keeper__NotAuthorized.selector, "createCurrency is delayed");

        _runCalls(curator, Deploy.scheduleCalls(g.governance, calls));
        SafeBatch.Call[] memory execution = Deploy.executeCalls(g.governance, calls);
        assertEq(_failedWith(curator, execution[0]), IAccessManager.AccessManagerNotReady.selector, "not early");
        vm.warp(block.timestamp + a.delay - 1);
        assertEq(_failedWith(curator, execution[0]), IAccessManager.AccessManagerNotReady.selector, "not 1 s early");

        // Nobody else can run what the Curator scheduled, even once it is ready.
        vm.warp(block.timestamp + 1);
        assertEq(
            _failedWith(makeAddr("stranger"), execution[0]),
            IAccessManager.AccessManagerUnauthorizedCall.selector,
            "the schedule is the Curator's alone"
        );
        assertEq(g.oracleGate.rate(a.oracle.currencyId), 0, "nothing was registered");
    }

    /// @dev The whole runbook: genesis, role delays, float, Issuer, hooks, permit, then the Curator's schedule and
    /// execute, and every end-state assertion.
    function test_mainnetFork_admitsNgnThroughTheDelayedCurator() public {
        _setRoleDelays();
        _fundFloat();
        Admission memory a = _prepareAdmission();

        uint256 aUBefore = g.metaVifi.aU();
        uint256 custodyBefore = IERC20(Addresses.USDC).balanceOf(address(g.metaVifi));
        uint256 poolManagerCngnBefore = IERC20(a.p.rwaFiat).balanceOf(Addresses.POOL_MANAGER);

        SafeBatch.Call[] memory calls =
            Deploy.admissionCalls(g.oracleGate, g.keeper, a.oracle, a.request, a.p, a.permit);
        _runCalls(curator, Deploy.scheduleCalls(g.governance, calls));
        vm.warp(block.timestamp + a.delay);
        uint256 executeGas = _runCallsMeasured(curator, Deploy.executeCalls(g.governance, calls));
        console.log("admission execute gas, three calls:", executeGas);

        bytes32 id = keccak256(bytes(a.p.currencyName));
        _assertCurrencyLive(a, id);
        _assertIssuerLegsPulled(a, id, aUBefore, custodyBefore, poolManagerCngnBefore);
        _assertRolesAfterAdmission();
        _assertVerifyGenesis();
        _assertProofRequestOnPinnedVerifier(id);
        _assertGrantDelaysLanded();
    }

    /// @dev The launch venues, listed as `propose-list-adapter` lists them: Morpho Prime first at its configured
    /// cap, then sUSDS, whose cap the ramp holds to a share of the float. Each is the Curator's delayed batch, and
    /// the core reads each real venue when it lists it.
    function test_mainnetFork_listsTheLaunchVenuesThroughTheDelayedCurator() public {
        _setRoleDelays();
        _fundFloat();
        string memory config = vm.readFile(CONFIG);

        address prime = Deploy.resolveAycVenue(config, block.chainid, address(0));
        assertEq(prime, Addresses.MORPHO_PRIME_USDC, "the default venue is the pinned Morpho Prime");
        ERC4626Adapter primeAdapter = Deploy.aycAdapter(g.metaVifi, prime);
        DataTypes.AdmissionParams memory primeParams = _listAdapter(config, primeAdapter);
        assertEq(
            primeParams.exposureCap,
            vm.parseUint(vm.parseTomlString(config, ".ayc.exposure_cap")),
            "first listing: the configured cap"
        );

        SusdsAdapter susdsAdapter = Deploy.susdsAdapter(g.metaVifi, config, block.chainid);
        DataTypes.AdmissionParams memory susdsParams = _listAdapter(config, susdsAdapter);
        assertEq(susdsParams.exposureCap, Deploy.rampCap(g.metaVifi, config), "second listing: held to the ramp");
        assertLt(susdsParams.exposureCap, primeParams.exposureCap, "which is below the configured cap");

        assertEq(g.metaVifi.adapterCount(), 2, "both venues are listed");
        assertEq(g.metaVifi.adapters(0), address(primeAdapter), "Morpho Prime is first in the payment order");
        assertEq(g.metaVifi.adapters(1), address(susdsAdapter), "sUSDS is second");
        assertEq(g.metaVifi.gainCeilingBps(address(primeAdapter)), 2_000, "the config's gain ceiling");
        assertEq(Deploy.listedVenue(config, block.chainid, address(susdsAdapter)), Addresses.SUSDS, "sUSDS reads back");
    }

    /// @dev One delayed Curator listing: the params from config and the core's ramp, schedule, wait, execute.
    function _listAdapter(string memory config, BaseAYCAdapter adapter)
        internal
        returns (DataTypes.AdmissionParams memory params)
    {
        params = Deploy.listingParams(g.metaVifi, config, block.chainid, address(adapter));
        SafeBatch.Call[] memory calls = Deploy.listAdapterCall(g.metaVifi, adapter, params);
        uint32 delay = Deploy.curatorDelay(g.governance, curator, calls);
        assertEq(delay, CURATOR_DELAY, "the listing waits the Curator's delay");
        _runCalls(curator, Deploy.scheduleCalls(g.governance, calls));
        vm.warp(block.timestamp + delay);
        _runCalls(curator, Deploy.executeCalls(g.governance, calls));
    }

    /// @dev The registry, the pools, the oracle and the hooks all know the currency.
    function _assertCurrencyLive(Admission memory a, bytes32 id) internal view {
        DataTypes.Currency memory c = g.metaVifi.currency(id);
        assertEq(c.issuer, issuer, "the Issuer is the stand-in");
        assertEq(c.rwaFiat, Addresses.CNGN, "paired against the pinned cNGN");
        assertEq(c.provision, NGN_PROVISION, "provision recorded");
        assertEq(c.gamma, a.p.gamma, "the file's fee rate");
        assertEq(c.genesisOr, a.oracle.genesisRate, "built at the file's genesis rate");
        assertEq(address(c.rateSource), address(g.oracleGate), "priced by the genesis gate");
        assertEq(c.sU, NGN_PROVISION, "the whole provision is escrowed behind the tokens");
        assertGt(g.metaVifi.navLP(id), 0, "the vpAMM position is held by the core");
        assertFalse(c.terminated, "the currency is live");

        assertEq(g.oracleGate.rate(id), a.oracle.genesisRate, "the gate reads the genesis rate");
        assertTrue(g.oracleGate.isBound(id), "the proof request is bound");
        assertFalse(g.oracleGate.isStale(id), "and the rate is fresh");

        assertEq(ssAMMHook(a.p.ssammHook).currencyId(), id, "the ssAMM hook is bound to the currency");
        assertGt(ssAMMHook(a.p.ssammHook).totalShares(), 0, "the ssAMM has Guarantor shares from birth");
        assertEq(g.metaVifi.currencyIds(0), id, "the first registry entry");
    }

    /// @dev The Issuer paid exactly its stake and its seed, and held nothing back or left behind.
    function _assertIssuerLegsPulled(
        Admission memory a,
        bytes32 id,
        uint256 aUBefore,
        uint256 custodyBefore,
        uint256 poolManagerCngnBefore
    ) internal view {
        (, uint256 seedPulled) = g.factory.seedAmounts(id);
        assertEq(seedPulled, NGN_SEED, "genesis pulled the runbook's seed");
        assertEq(IERC20(Addresses.USDC).balanceOf(issuer), 0, "the Issuer's whole USDC stake was pulled");
        assertEq(IERC20(a.p.rwaFiat).balanceOf(issuer), 0, "and its whole cNGN seed");
        assertEq(IERC20(Addresses.USDC).allowance(issuer, Addresses.PERMIT2), 0, "the USDC approval is spent exactly");
        assertEq(IERC20(a.p.rwaFiat).allowance(issuer, Addresses.PERMIT2), 0, "the cNGN approval is spent exactly");
        assertEq(
            IERC20(Addresses.USDC).balanceOf(address(g.metaVifi)) - custodyBefore,
            NGN_ISSUER_STAKE,
            "the core's custody rose by the Issuer's stake"
        );
        assertEq(aUBefore - g.metaVifi.aU(), NGN_FLOAT_LEG, "and the float paid the other 90%");
        assertEq(
            IERC20(a.p.rwaFiat).balanceOf(Addresses.POOL_MANAGER) - poolManagerCngnBefore,
            NGN_SEED,
            "the whole cNGN seed sits in the PoolManager"
        );
        assertEq(
            ssAMMHook(a.p.ssammHook).shares(issuer) + ssAMMHook(a.p.ssammHook).shares(address(0)),
            ssAMMHook(a.p.ssammHook).totalShares(),
            "the Issuer holds every ssAMM share but the locked minimum"
        );
        assertTrue(
            ISignatureTransfer(Addresses.PERMIT2).nonceBitmap(issuer, a.permit.nonce >> 8)
                    & (1 << (a.permit.nonce & 0xff)) != 0,
            "the permit nonce is spent"
        );
    }

    /// @dev The admission changed no role: the stand-ins still hold what genesis gave them and the deploy key
    /// holds nothing, and the Curator carries the delay the Owner set.
    function _assertRolesAfterAdmission() internal view {
        (address[5] memory holders, uint64[5] memory roles) = _holders();
        for (uint256 i = 0; i < ROLE_COUNT; i++) {
            (bool seated, uint32 executionDelay) = g.governance.hasRole(roles[i], holders[i]);
            assertTrue(seated, "stand-in seated");
            assertEq(executionDelay, roles[i] == g.governance.CURATOR_ROLE() ? CURATOR_DELAY : 0, "role delay");
            (bool deployKeySeated,) = g.governance.hasRole(roles[i], deployKey);
            assertFalse(deployKeySeated, "the deploy key holds no role");
        }
    }

    /// @dev `check_proof_requests`: a bound request names the chain's pinned Reclaim verifier.
    function _assertProofRequestOnPinnedVerifier(bytes32 id) internal view {
        (address verifier,,) = IOracleZk(g.oracleGate.zk()).proofRequests(id);
        assertEq(verifier, Addresses.RECLAIM_VERIFIER, "the proof request names the pinned Reclaim verifier");
        assertEq(verifier, Addresses.reclaimVerifier(), "and the chain's resolved one");
        assertGt(verifier.code.length, 0, "which holds code");
    }

    /// @dev The role grant delays the Admin set land after the minimum setback, on all five roles.
    function _assertGrantDelaysLanded() internal {
        (, uint64[5] memory roles) = _holders();
        for (uint256 i = 0; i < ROLE_COUNT; i++) {
            assertEq(g.governance.getRoleGrantDelay(roles[i]), 0, "still pending inside the setback");
        }
        vm.warp(block.timestamp + MIN_SETBACK);
        for (uint256 i = 0; i < ROLE_COUNT; i++) {
            assertEq(g.governance.getRoleGrantDelay(roles[i]), GRANT_DELAY, "the role grant delay applies");
        }
        assertEq(Deploy.grantDelayCalls(g.governance, GRANT_DELAY).length, 0, "a rerun proposes nothing");
        assertEq(Deploy.curatorDelayCalls(g.governance, curator, CURATOR_DELAY).length, 0, "nor a second Owner call");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              verify-genesis ( the Solidity half )          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What `tooling/verify_deployment.py` checks and a Solidity test can: the pointers, the pinned
    /// third-party addresses, the five roles, and the gate's doors. It cannot run here: the build-artifact code
    /// comparison and the masked immutables (they read `out/` and the broadcast record), the receipt checks, the
    /// record's commit ancestry, the two-RPC cross-check, and the log replay against an RPC (the replay of this
    /// test's own recorded logs stands in for it, see `_assertReplayedHolders`). The core's `vault` slot has no
    /// getter and is proven by the float deposit, which reaches `putFloat` only through the bound vault.
    function _assertVerifyGenesis() internal view {
        address core = address(g.metaVifi);
        assertEq(g.metaVifi.factory(), address(g.factory), "core.factory()");
        assertEq(g.metaVifi.keeper(), address(g.keeper), "core.keeper()");
        assertEq(g.metaVifi.governance(), address(g.governance), "core.governance()");
        assertEq(address(g.keeper.metaVifi()), core, "keeper.metaVifi()");
        assertEq(address(g.keeper.factory()), address(g.factory), "keeper.factory()");
        assertEq(g.factory.vpammHook(), g.door, "factory.vpammHook()");
        assertGt(g.oracleGate.zk().code.length, 0, "gate.zk() holds code");
        assertEq(IOracleZk(g.oracleGate.zk()).gate(), address(g.oracleGate), "zk.gate()");
        assertEq(address(g.factory.meta()), core, "factory.meta()");
        assertEq(g.factory.oracleGate(), address(g.oracleGate), "factory.oracleGate()");
        assertEq(vpAMMHook(g.door).metaVifi(), core, "vpAMMHook.metaVifi()");
        assertEq(address(vpAMMHook(g.door).poolManager()), address(g.metaVifi.poolManager()), "vpAMMHook.poolManager()");
        assertEq(address(g.keeper.poolManager()), address(g.metaVifi.poolManager()), "keeper.poolManager()");
        assertEq(address(g.metaVifi.usdc()), g.keeper.usdc(), "keeper.usdc()");
        assertEq(IERC4626(address(g.vault)).asset(), address(g.metaVifi.usdc()), "vault.asset()");

        // The pinned third-party addresses, not the record's word for them.
        assertEq(address(g.metaVifi.usdc()), Addresses.USDC, "core.usdc() is the pinned USDC");
        assertEq(address(g.metaVifi.poolManager()), Addresses.POOL_MANAGER, "core.poolManager() is the pinned one");
        assertEq(address(g.keeper.permit2()), Addresses.PERMIT2, "keeper.permit2() is the pinned Permit2");

        // The gate's doors: nine to the Curator, one to the Guardian.
        bytes4[9] memory curated = [
            IOracleGate.registerCurrency.selector,
            IOracleGate.bindProofRequest.selector,
            IOracleGate.setGuard.selector,
            IOracleGate.setBandBps.selector,
            IOracleGate.setMoveBudgetBps.selector,
            IOracleGate.setTauO.selector,
            IOracleGate.setTauM.selector,
            IOracleGate.setTauStale.selector,
            IOracleGate.resetAnchor.selector
        ];
        for (uint256 i = 0; i < curated.length; i++) {
            assertEq(
                g.governance.getTargetFunctionRole(address(g.oracleGate), curated[i]),
                g.governance.CURATOR_ROLE(),
                "gate door is the Curator's"
            );
        }
        assertEq(
            g.governance.getTargetFunctionRole(address(g.oracleGate), IOracleGate.approveAnchorReset.selector),
            g.governance.GUARDIAN_ROLE(),
            "the anchor-reset approval is the Guardian's"
        );

        // The five roles: each stand-in holds its role, the deploy key none.
        (address[5] memory holders, uint64[5] memory roles) = _holders();
        for (uint256 i = 0; i < ROLE_COUNT; i++) {
            (bool seated,) = g.governance.hasRole(roles[i], holders[i]);
            assertTrue(seated, "holder seated");
            (bool deployKeySeated,) = g.governance.hasRole(roles[i], deployKey);
            assertFalse(deployKeySeated, "the deploy key holds no role");
        }
    }

    /// @dev `check_governance_events` over the logs recorded across genesis: folding every `RoleGranted` and
    /// `RoleRevoked` the governance emitted leaves exactly the stand-in in each role.
    function _replayRoleEvents(VmSafe.Log[] memory logs) internal {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(g.governance) || logs[i].topics.length < 3) continue;
            uint64 role = uint64(uint256(logs[i].topics[1]));
            address account = address(uint160(uint256(logs[i].topics[2])));
            if (logs[i].topics[0] == IAccessManager.RoleGranted.selector) {
                if (!replayedMember[role][account]) {
                    replayedMember[role][account] = true;
                    replayedCount[role]++;
                }
            } else if (logs[i].topics[0] == IAccessManager.RoleRevoked.selector) {
                if (replayedMember[role][account]) {
                    replayedMember[role][account] = false;
                    replayedCount[role]--;
                }
            }
        }
    }

    function _assertReplayedHolders() internal view {
        (address[5] memory holders, uint64[5] memory roles) = _holders();
        for (uint256 i = 0; i < ROLE_COUNT; i++) {
            assertTrue(replayedMember[roles[i]][holders[i]], "the replay leaves the stand-in in the role");
            assertEq(replayedCount[roles[i]], 1, "and nobody else");
            assertFalse(replayedMember[roles[i]][deployKey], "least of all the deploy key");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Helpers                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _runCalls(address sender, SafeBatch.Call[] memory calls) internal {
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(sender);
            (bool ok,) = calls[i].to.call{value: calls[i].value}(calls[i].data);
            assertTrue(ok, "Safe call succeeds");
        }
    }

    /// @dev `_runCalls`, summing the gas each call reports.
    function _runCallsMeasured(address sender, SafeBatch.Call[] memory calls) internal returns (uint256 total) {
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(sender);
            (bool ok,) = calls[i].to.call{value: calls[i].value}(calls[i].data);
            assertTrue(ok, "Safe call succeeds");
            total += vm.lastFrameGas().gasTotalUsed;
        }
    }

    /// @dev The selector `call_` reverts with when `sender` sends it, which must revert.
    function _failedWith(address sender, SafeBatch.Call memory call_) internal returns (bytes4 selector) {
        vm.prank(sender);
        (bool ok, bytes memory returned) = call_.to.call{value: call_.value}(call_.data);
        assertFalse(ok, "the call is refused");
        selector = bytes4(returned);
    }
}
