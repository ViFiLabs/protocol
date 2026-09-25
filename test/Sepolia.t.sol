// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Addresses} from "src/Addresses.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {ERC4626Adapter} from "src/ERC4626Adapter.sol";
import {GenesisMath} from "src/GenesisMath.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifiFloatStrategy} from "src/MetaVifiFloatStrategy.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {VarqHook} from "src/VarqHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {MockAggregator} from "src/mocks/MockAggregator.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Deploy} from "script/helpers/Deploy.sol";

interface IERC20Meta {
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
}

interface IPosm {
    function poolManager() external view returns (address);
    function name() external view returns (string memory);
}

interface ISingleton {
    function apiVersion() external view returns (string memory);
    function FACTORY() external view returns (address);
}

/// @notice The Base Sepolia rows, against the live chain. `Addresses.t.sol` is the mainnet
/// twin; this proves the 84532 rows resolve to addresses that exist and identify themselves.
/// @dev No block pin: the rented addresses are long-lived and the suite creates only new state,
/// and a pinned Sepolia block is the first thing a public endpoint refuses to serve.
contract SepoliaAddressesTest is Test {
    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE_SEPOLIA"));
    }

    function _eq(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }

    function test_sepolia_rowsAreLiveAndNamed() public view {
        assertEq(block.chainid, Addresses.BASE_SEPOLIA, "chain");
        assertEq(Addresses.usdc(), Addresses.USDC_BASE_SEPOLIA, "usdc view resolves");
        assertEq(Addresses.poolManager(), Addresses.POOL_MANAGER_BASE_SEPOLIA, "poolmanager view resolves");
        assertEq(Addresses.positionManager(), Addresses.POSITION_MANAGER_BASE_SEPOLIA, "positionmanager view resolves");

        assertTrue(_eq(IERC20Meta(Addresses.USDC_BASE_SEPOLIA).symbol(), "USDC"), "usdc symbol");
        assertEq(IERC20Meta(Addresses.USDC_BASE_SEPOLIA).decimals(), 6, "usdc dp");

        assertGt(Addresses.POOL_MANAGER_BASE_SEPOLIA.code.length, 0, "poolmanager code");
        assertTrue(_eq(IPosm(Addresses.POSITION_MANAGER_BASE_SEPOLIA).name(), "Uniswap v4 Positions NFT"), "posm name");
        assertEq(
            IPosm(Addresses.POSITION_MANAGER_BASE_SEPOLIA).poolManager(),
            Addresses.POOL_MANAGER_BASE_SEPOLIA,
            "posm binds the sepolia poolmanager"
        );

        assertTrue(_eq(ISingleton(Addresses.YEARN_TOKENIZED_STRATEGY).apiVersion(), "3.0.4"), "singleton apiVersion");
        assertEq(
            ISingleton(Addresses.YEARN_TOKENIZED_STRATEGY).FACTORY(),
            Addresses.YEARN_FACTORY,
            "singleton and factory are one Yearn deployment"
        );
    }
}

/// @notice The testnet deployment end to end on a Base Sepolia fork: the real rented
/// infrastructure (v4 PoolManager and PositionManager, Yearn's v3.0.4 singleton) with mocks
/// for the escrow asset, the NGN/USD feed, the fiat leg and the AYC vault.
/// @dev Every construction goes through `script/helpers/Deploy.sol`, the same library the
/// scripts call, so this is the rehearsal for `00_SepoliaMocks` through `03_CreateCurrency`
/// with the broadcast replaced by a fork.
contract SepoliaDeploymentTest is Test {
    /// @dev P_R and rho, restated here because this suite is plain `Test` (no `ForkFixture`) and
    /// the core no longer exposes the two ratios: the read layer owns them.
    function _pRAt(MetaVifi core, bytes32 ccy) internal view returns (uint256) {
        MetaVifi.Currency memory c = core.currency(ccy);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    function _rhoAt(MetaVifi core, bytes32 ccy) internal view returns (uint256) {
        MetaVifi.Currency memory c = core.currency(ccy);
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(core.poolManager(), PoolIdLibrary.toId(c.vpammKey));
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, 1 << 96);
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    uint256 internal constant RR_MAX = 1.5e18;
    uint256 internal constant PAUSE_MAX = 7 days; // canon's G-49 ceiling, and config.toml's pause_max
    uint256 internal constant DEFEND_WINDOW = 1 days; // canon's defend window, and its compiled floor
    uint256 internal constant DEFEND_CAP_BPS = 2_500;

    /// @dev The committed `[termination]` figures, PROVISIONAL while the addenda await the
    /// contracts sitting -- this suite deploys what `config.toml` deploys.
    uint256 internal constant THETA_MIN = 0.05e18;
    uint256 internal constant THETA_MIN_FLOOR = 0.01e18;
    uint256 internal constant THETA_MIN_CEILING = 0.1e18;
    uint256 internal constant GRACE_WINDOW = 7 days;
    uint256 internal constant GRACE_WINDOW_FLOOR = 1 days;
    uint256 internal constant GRACE_WINDOW_CEILING = 30 days; // canon's 25%, and its compiled ceiling
    uint256 internal constant MAX_GAMMA = 5e16; // canon's G-48 5%
    uint256 internal constant ORACLE_MAX_AGE = 72 hours; // canon's tau_stale (D79)
    uint256 internal constant FLOAT = 500_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant TICK_SPACING = 60;
    int256 internal constant NGN_USD_OPEN = 75_576;
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant VENUE_DEPOSIT = 100_000e6;
    uint256 internal constant YIELD = 1_000e6;
    uint256 internal constant WITHDRAW = 100_000e6;

    MetaVifi internal meta;
    VifiKeeper internal keeper;
    ViFiFactory internal factory;
    MetaVifiFloatStrategy internal strategy;
    ERC4626Adapter internal adapter;
    ChainlinkRateSource internal rateSource;
    MockUSDC internal usdc;
    MockFiat internal fiat;
    MockAggregator internal feed;
    MockERC4626 internal vault;
    SSAMMHook internal hook;

    bytes32 internal id;
    uint256 internal oR;
    uint256 internal premium;
    GenesisMath.Genesis internal g;
    uint256 internal hookSalt;

    address internal lp = makeAddr("lp");
    address internal issuer = makeAddr("issuer");

    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE_SEPOLIA"));

        // 1. Genesis, through the Deploy library the script uses. The escrow asset is the mock
        //    from `00_SepoliaMocks`, which is what makes the mainnet-sized provision possible.
        Deploy.checkRentedInfra();
        Deploy.checkYearnSingleton();
        usdc = new MockUSDC();
        // Governance first, as `DeployVifi` does: the core takes its address as an immutable.
        // This test contract holds every role, so the wiring below needs no pranks -- the role
        // boundaries themselves are asserted in `GovernanceGates.t.sol`, not in a deploy rehearsal.
        VifiGovernance governance = Deploy.governance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: address(this),
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        meta = Deploy.metaVifi(
            RR_MAX,
            address(usdc),
            address(governance),
            PAUSE_MAX,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            Deploy.TerminationBounds({
                thetaMinFloor: THETA_MIN_FLOOR,
                thetaMinCeiling: THETA_MIN_CEILING,
                graceWindow: GRACE_WINDOW,
                graceWindowFloor: GRACE_WINDOW_FLOOR,
                graceWindowCeiling: GRACE_WINDOW_CEILING
            })
        );
        // The door is mined with the core's address, then handed to the factory (D108).
        address pm = address(meta.poolManager());
        (address door, uint256 doorSalt) = Deploy.mineVpammHook(address(this), pm, address(meta), hookSalt);
        hookSalt = doorSalt + 1;
        assertEq(address(Deploy.vpammHook(pm, address(meta), bytes32(doorSalt))), door, "the door at the mined salt");
        factory = Deploy.factory(meta, MAX_GAMMA, door);
        Deploy.bindGovernance(governance, meta, factory);
        Deploy.bindFactory(meta, factory);
        keeper = Deploy.keeper(meta, factory);
        Deploy.bindKeeper(governance, keeper);
        strategy = Deploy.floatStrategy(meta);
        Deploy.bindFloatStrategy(meta, strategy);

        // 2. The float, funded the way an LP funds it, through the real Yearn singleton.
        usdc.mint(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(address(usdc)).approve(address(strategy), FLOAT);
        IERC4626(address(strategy)).deposit(FLOAT, lp);
        vm.stopPrank();

        // 3. The three mocks, and the AYC venue over the vault one.
        fiat = new MockFiat("cNGN", "cNGN", 6);
        feed = new MockAggregator(8, NGN_USD_OPEN, true);
        vault = new MockERC4626(IERC20(address(usdc)), "Mock Yield USDC", "myUSDC");
        adapter = Deploy.aycAdapter(meta, MAX_GAIN_BPS, address(vault));
        Deploy.bindAdapter(meta, adapter);

        // 4. The currency: rate source over the mock feed, per-currency hook mined and
        //    deployed, then the registration that draws the provision.
        rateSource = Deploy.rateSource(address(feed), ORACLE_MAX_AGE);
        oR = rateSource.rate();
        premium = oR / 20;
        g = GenesisMath.construct(PROVISION * 1e12, oR, premium, BUFFER);
        hook = _deployHookFor(SSAMM_A);
        // The Issuer's genesis fiat leg, which `createCurrency` pulls inside its lock (D116). On
        // the real cNGN, minting it is the step gated behind the operator's whitelist.
        fiat.mint(issuer, g.wF / 1e12);
        vm.prank(issuer);
        fiat.approve(address(keeper), g.wF / 1e12);
        id = keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
                rwaFiat: address(fiat),
                rateSource: address(rateSource),
                issuer: issuer,
                provision: PROVISION,
                premium: premium,
                buffer: BUFFER,
                gamma: 0,
                thetaMin: THETA_MIN,
                alphaBps: 10_000,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVarqHook()),
                vpammFee: 0,
                vpammTickSpacing: TICK_SPACING
            })
        );
    }

    /// @dev One mined hook per currency, against this test contract because under `forge test`
    /// the create really is sent by it — the script path mines against `CREATE2_PROXY`
    /// instead, and `Deploy.mineSsammHook` takes the deployer as an argument for exactly that
    /// reason.
    /// @dev The currency's VARQ hook (D107), mined the same way against this test contract.
    function _deployVarqHook() internal returns (VarqHook fresh) {
        address pm = address(meta.poolManager());
        (address candidate, uint256 salt) =
            Deploy.mineVarqHook(address(this), pm, address(meta), address(usdc), hookSalt);
        hookSalt = salt + 1;
        fresh = Deploy.varqHook(pm, address(meta), address(usdc), bytes32(salt));
        assertEq(address(fresh), candidate, "the VARQ hook deployed at the mined salt");
    }

    function _deployHookFor(uint256 a) internal returns (SSAMMHook fresh) {
        (address candidate, uint256 salt) = Deploy.mineSsammHook(address(this), a, 7 days, hookSalt);
        hookSalt = salt + 1;
        fresh = Deploy.ssammHook(a, 7 days, bytes32(salt));
        assertEq(address(fresh), candidate, "the hook deployed at the mined salt");
    }

    function test_sepolia_genesis_registersPricesAndBooks() public view {
        assertEq(meta.currency(id).provision, PROVISION, "provision recorded");
        assertEq(meta.currency(id).genesisOr, oR, "genesis O_R recorded");
        assertGt(meta.navLP(id), 0, "vpAMM position held by the core");
        assertEq(meta.maxDraw(), FLOAT - PROVISION, "the whole provision left the float");

        // The books Definition 10 says genesis produces, to the unit: P0's mint leg plus the
        // float leg plus P6, so `S_U = E_U = Delta`, `H_U = 0` and `C_U = zeta*Delta`.
        assertEq(meta.currency(id).sU, PROVISION, "sU is the whole provision");
        assertEq(meta.currency(id).hU, 0, "H_U is empty: P6 moved the buffer into C_U");
        assertEq(_cU(meta, id), g.cU / 1e12, "C_U is the genesis buffer");

        // Genesis enters equilibrium: P_R = O_R exactly, and the pool opens at the parallel price.
        assertApproxEqAbs(_pRAt(meta, id), oR, 1, "P_R == O_R at genesis");
        assertApproxEqRel(_rhoAt(meta, id), premium, 1e12, "rho == I_R at genesis");
        assertGt(meta.navL(), 0, "the L-book is valued");
    }

    /// @dev The genesis seed ran inside `createCurrency` (D116), paying the Issuer's whole fiat leg.
    function test_sepolia_stableLeg_seedsFromTheIssuer() public view {
        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(fiat.balanceOf(issuer), 0, "the Issuer's whole fiat leg went in");
        assertEq(c.ft.balanceOf(issuer), 0, "and it holds shares, not loose W_F");

        assertGt(hook.totalShares(), 0, "S_G > 0 from birth");
        assertEq(hook.shares(address(0)), hook.MINIMUM_LIQUIDITY(), "the locked minimum is reserved");
        assertEq(
            hook.shares(issuer) + hook.shares(address(0)),
            hook.totalShares(),
            "the Issuer holds everything but the locked minimum"
        );
    }

    function test_sepolia_currencyConfig_parsesAndIsFeasible() public view {
        string memory toml = vm.readFile("config/ngn.config.toml");
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, block.chainid, address(rateSource), address(hook), address(0));
        // The chain table names the live `00_SepoliaMocks` pair, not this fixture's fresh mocks.
        assertEq(IERC20Meta(p.rwaFiat).decimals(), 6, "rwa is live and 6 dp");
        assertEq(
            MockAggregator(Deploy.resolveCurrencyOracle(toml, block.chainid)).decimals(), 8, "oracle is live and 8 dp"
        );
        assertEq(p.provision, PROVISION, "provision is the mainnet figure");
        assertEq(p.buffer, BUFFER, "zeta");
        assertEq(p.ssammA, SSAMM_A, "A");
        assertTrue(p.issuer != address(0), "issuer placeholder is set");
        // `premium` and `oracle_open` are per chain, keys in `[currency.<chainId>]`, so consistency
        // is checked against that chain's own opening answer, not this fixture's fresh feed.
        uint256 oCfg = (1e18 * 1e8) / uint256(Deploy.resolveOracleOpen(toml, block.chainid));
        assertEq(p.premium, oCfg / 20, "premium is O_R / 20 off the chain's oracle_open");
        // GenesisMath reverts `Infeasible` past (2/3)*O_R at this zeta, so the construction IS
        // the feasibility check `create-currency-simulate` performs before a broadcast.
        GenesisMath.construct(p.provision * 1e12, oCfg, p.premium, p.buffer);
    }

    function test_sepolia_aycVenue_depositEarnsAndPaysOut() public {
        uint256 cUBefore = _cU(meta, id);

        // 1. The core deploys idle USDC into the vault through the adapter.
        meta.deployIdle(VENUE_DEPOSIT);
        assertEq(adapter.principal(), VENUE_DEPOSIT, "the basis is the dollars in");
        assertGt(vault.balanceOf(address(adapter)), 0, "the vault holds the position");
        assertEq(meta.aycValue(), VENUE_DEPOSIT, "marked at basis");

        // 2. Yield arrives as a donation: the mock vault has no strategy.
        uint256 vaultBal = IERC20(address(usdc)).balanceOf(address(vault));
        deal(address(usdc), address(vault), vaultBal + YIELD, true);

        // 3. The mark recognizes it, `∝ E_U` across the live registry, into the purse. The one
        //    wei of slack is the vault's `previewRedeem` floor, not a split error.
        uint256 gain = keeper.markYield();
        assertApproxEqAbs(gain, YIELD, 1, "the gain is recognized to the unit");
        assertEq(_cU(meta, id) - cUBefore, gain, "and lands in C_U in full");

        // 4. Deploy the rest of the idle balance, so a withdrawal MUST come out of the venue.
        meta.deployIdle(IERC20(address(usdc)).balanceOf(address(meta)));

        // 5. The LP exits through the strategy; the core sources the dollars from the venue.
        uint256 lpBefore = IERC20(address(usdc)).balanceOf(lp);
        uint256 vaultBefore = IERC20(address(usdc)).balanceOf(address(vault));
        vm.prank(lp);
        IERC4626(address(strategy)).withdraw(WITHDRAW, lp, lp);
        assertEq(IERC20(address(usdc)).balanceOf(lp) - lpBefore, WITHDRAW, "the LP was paid in full");
        assertEq(vaultBefore - IERC20(address(usdc)).balanceOf(address(vault)), WITHDRAW, "and the venue paid it");
        assertEq(adapter.principal(), FLOAT - WITHDRAW, "the basis followed the withdrawal down");
    }

    /// @dev C_U = S_U - S_R, USDC 6 dp. The core no longer exposes `cU(id)`; the read layer owns
    /// it, so this standalone suite restates the identity. `ForkFixture` carries the same helper
    /// for the fork suites.
    function _cU(MetaVifi core, bytes32 id_) internal view returns (uint256) {
        MetaVifi.Currency memory c = core.currency(id_);
        uint256 sR = c.rt.totalSupply() / 1e12;
        if (c.sU < sR) revert MetaVifi.HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }
}
