// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {ChainlinkRateSource} from "src/oracle/ChainlinkRateSource.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ViFiFactory} from "src/core/ViFiFactory.sol";
import {MockAggregator} from "src/mocks/MockAggregator.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {SSAMMHook} from "src/hooks/SSAMMHook.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice The router the live Sepolia deployment was built with. Its source left the tree with
/// D105; the deployed contract still answers these two calls.
interface IDeployedRouter {
    function usdcToFiat(bytes32 id, uint256 usdcIn, uint256 minFiatOut, address to) external returns (uint256);
    function fiatToUsdc(bytes32 id, uint256 fiatIn, uint256 minUsdcOut, address to) external returns (uint256);
}

/// @notice The live Sepolia core's registry entry, in the layout it was deployed with: the struct
/// before `varqKey` was appended (D107). The deployed core answers `currency` with this shape.
interface IDeployedCore {
    struct DeployedCurrency {
        address ft;
        address rt;
        address rateSource;
        PoolKey vpammKey;
        bool ftIsCurrency0;
        PoolKey ssammKey;
        address rwaFiat;
        address issuer;
        uint256 provision;
        uint256 premium;
        uint256 buffer;
        uint256 gamma;
        uint256 alphaBps;
        uint256 genesisOr;
        uint256 sU;
        uint256 zF;
        uint256 zR;
        uint256 hU;
        uint256 qU;
        uint256 bU;
        bool terminated;
        uint256 lockedD;
    }

    function currency(bytes32 id) external view returns (DeployedCurrency memory);
}

/// @notice COP on the already-deployed Base Sepolia system, checked against `config/cop.config.toml`
/// on a fork: the config parses and is feasible, and the registered VFE matches it.
/// @dev Addresses are the committed records in `deployments/84532.md` and
/// `broadcast/<Script>/84532/run-latest.json`, read from the chain on every run. `RPC_BASE_SEPOLIA`
/// must be set. No block pin: the system is long-lived and the test only reads.
contract AddCurrencyTest is Test {
    address internal constant CORE = 0xAF59A0bAFA24Cb78ECD222E8036536DC0e22313B;
    address internal constant ROUTER = 0xb7d3cBC2Fa1162a5DBd172d537787d66434c5264;
    address internal constant USDC = 0x7b0517D2fef353BeD26Dbe012cd7b0F089C48563;
    /// @dev The LIVE Sepolia registration predates the code rename, so its id is `keccak256("vCOP")`;
    /// a fresh registration now derives `keccak256("COP")`.
    bytes32 internal constant COP_ID = 0x2748e8b045a2581b34cfb06beb4c4c6572d1a65799192c98a680dd690e4b6495;
    bytes32 internal constant COP_CODE_ID = keccak256(bytes("COP"));
    address internal constant COP_FT = 0xb023af7cb008F914Cb15C7afEF167285b783f164;
    address internal constant COP_RT = 0x19e383D7d70383a9c2805543691e3f0DE8c7E243;
    address internal constant COP_HOOK = 0xD43b6Ad9FbcF493A022E59064BAFfE432b956A88;
    address internal constant COP_RATE_SOURCE = 0x9a22604867B951c9Fd2fd5a1e2d49098e68Ddaa6;

    bytes32 internal constant NGN_ID = keccak256(bytes("vNGN"));
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant SSAMM_A = 1_000;
    int256 internal constant COP_USD_OPEN = 31_550; // 8 dp, the official rate (3,169.53 COP/USD)
    uint256 internal constant ROUND_TRIP_USDC = 500e6;
    uint256 internal constant ORACLE_MAX_AGE = 72 hours; // canon's tau_stale (D79)

    IDeployedCore internal meta;
    string internal copToml;
    address internal copFiat;
    address internal copFeed;
    ChainlinkRateSource internal rateSource;

    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_BASE_SEPOLIA"));
        assertEq(block.chainid, Addresses.BASE_SEPOLIA, "fork chain");
        meta = IDeployedCore(CORE);
        copToml = vm.readFile("config/cop.config.toml");
        copFiat = Deploy.resolveCurrency(copToml, block.chainid, address(0), address(0), address(0)).rwaFiat;
        copFeed = Deploy.resolveCurrencyOracle(copToml, block.chainid);
        rateSource = Deploy.rateSource(copFeed, ORACLE_MAX_AGE);
    }

    /// @dev The config parses, resolves and clears `GenesisMath` against the live COP pair, which
    /// is what `create-currency CURRENCY=cop` reads.
    function test_copConfig_parsesAndIsFeasible() public view {
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(copToml, block.chainid, address(rateSource), COP_HOOK, address(0));

        assertEq(p.code, "COP", "code");
        assertEq(keccak256(bytes(p.code)), COP_CODE_ID, "the id a fresh registration derives");
        assertEq(COP_ID, keccak256(bytes("vCOP")), "the live VFE predates the rename");
        assertEq(p.provision, PROVISION, "provision is the mainnet figure");
        assertEq(p.buffer, 0.5e18, "zeta");
        assertEq(p.ssammA, SSAMM_A, "A");
        assertEq(p.premium, rateSource.rate() / 20, "premium is O_R / 20");
        assertEq(Deploy.resolveOracleOpen(copToml, block.chainid), COP_USD_OPEN, "oracle_open is the config value");
        (string memory fiatName, string memory fiatSymbol, uint8 fiatDp) = Deploy.resolveRwaFiatMeta(copToml);
        assertEq(fiatName, "cCOP", "fiat name");
        assertEq(fiatSymbol, "cCOP", "fiat symbol");
        assertEq(fiatDp, 6, "fiat decimals");
        assertEq(MockFiat(copFiat).decimals(), 6, "rwa is live and 6 dp");
        assertEq(MockAggregator(copFeed).decimals(), 8, "oracle is live and 8 dp");

        // The construction IS the feasibility check `create-currency-simulate` performs.
        GenesisMath.construct(p.provision * 1e12, rateSource.rate(), p.premium, p.buffer);
    }

    /// @dev The registered COP VFE matches the config and the recorded deployment, its genesis book
    /// is seeded, and the live NGN VFE is untouched.
    function test_cop_isRegisteredOnTheDeployedCore() public view {
        IDeployedCore.DeployedCurrency memory c = meta.currency(COP_ID);

        assertEq(address(c.ft), COP_FT, "FT");
        assertEq(address(c.rt), COP_RT, "RT");
        assertEq(c.rwaFiat, copFiat, "rwaFiat is the config's cCOP");
        assertEq(address(c.rateSource), COP_RATE_SOURCE, "rate source");
        assertEq(c.provision, PROVISION, "provision");
        assertEq(c.genesisOr, rateSource.rate(), "genesis O_R is the feed's rate");
        assertGt(SSAMMHook(address(c.ssammKey.hooks)).totalShares(), 0, "genesis book seeded");
        assertTrue(c.ft != meta.currency(NGN_ID).ft, "COP has its own FT");
    }

    /// @dev One expansion and one contraction through the deployed router on the COP VFE: USDC in
    /// mints vCOP and swaps it for cCOP, then cCOP back out sells for vCOP and burns it for USDC.
    /// The route is permissionless and the test mints its own USDC, so no prank is needed.
    function test_cop_roundTrip_expandsAndContracts() public {
        MockUSDC(USDC).mint(address(this), ROUND_TRIP_USDC);

        IERC20(USDC).approve(ROUTER, ROUND_TRIP_USDC);
        uint256 fiatOut = IDeployedRouter(ROUTER).usdcToFiat(COP_ID, ROUND_TRIP_USDC, 0, address(this));
        assertGt(fiatOut, 0, "expansion paid cCOP");

        IERC20(copFiat).approve(ROUTER, fiatOut);
        uint256 usdcOut = IDeployedRouter(ROUTER).fiatToUsdc(COP_ID, fiatOut, 0, address(this));

        assertGt(usdcOut, 0, "contraction paid usdc");
        assertLe(usdcOut, ROUND_TRIP_USDC, "the round trip cannot print usdc");
        assertGe(usdcOut, ROUND_TRIP_USDC * 99 / 100, "round trip stays within 1% of par");
    }
}
