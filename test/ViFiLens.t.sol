// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {ViFiLensStorage} from "src/ViFiLensStorage.sol";
import {IViFiLens} from "src/interfaces/IViFiLens.sol";

/// @notice Differential suite for the read lens: every getter is asserted
/// against the core's own answer for the same quantity, over a real genesis
/// on the rented stack. A wrong decode cannot agree by construction.
/// @dev The lens reads the core's public ABI, so the "decode" under test is
/// the field pick and the sum. Pinning each getter to `currency(id)`'s own
/// struct is what stops a getter drifting from the field it names.
contract ViFiLensTest is ForkFixture {
    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    IViFiLens internal lens;
    bytes32 internal ccy;

    // The vpAMM opens with a zero LP fee and 60-tick spacing.
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // Registration-fixed at construction, exactly Genesis.t.sol's fixture.
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;

    uint256 internal constant FLOAT_SIZE = 101_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    // I_R at the pinned block, derived off-chain from the feed's RAW answer
    // and NOT from the core: NGN/USD latestRoundData().answer = 75018 at 8 dp,
    // so O_R = 1e26 / 75018 = 1333013410114905755951 and I_R = O_R / 20.
    uint256 internal constant PREMIUM = 66650670505745287797;

    SSAMMHook internal hook;

    function setUp() public override {
        super.setUp();
        address rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        metaVifi = new MetaVifi(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER, RR_MAX);
        metaVifi.setFloatStrategy(lp);
        factory = new ViFiFactory(metaVifi);
        metaVifi.setFactory(address(factory));

        // The whole provision is drawn out of the float at genesis, so the
        // float is funded one dollar more to leave a non-zero remainder.
        fundUSDC(lp, FLOAT_SIZE);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), FLOAT_SIZE);
        metaVifi.putFloat(FLOAT_SIZE);
        vm.stopPrank();

        hook = _deployHookFor(SSAMM_A);
        ViFiFactory.CurrencyParams memory p = ViFiFactory.CurrencyParams({
            name: "ViFi vNGN",
            symbol: "vNGN",
            rwaFiat: Addresses.CNGN,
            rateSource: rateSource,
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: SSAMM_FEE,
            ssammHook: address(hook),
            vpammFee: VPAMM_FEE,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
        ccy = factory.createCurrency(p);
        lens = new ViFiLens(metaVifi);
    }

    function test_core_isTheBoundCore() public view {
        assertEq(address(lens.core()), address(metaVifi));
    }

    function test_version_nonEmpty() public view {
        assertGt(bytes(lens.version()).length, 0);
    }

    function test_float_zeroOnFreshCoreAndMatchesAUEverywhere() public {
        MetaVifi fresh = new MetaVifi(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POOL_MANAGER, RR_MAX);
        IViFiLens freshLens = new ViFiLens(fresh);
        assertEq(freshLens.float(), 0, "fresh core reads zero");

        fresh.setFloatStrategy(lp);
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(fresh), 1_000e6);
        fresh.putFloat(1_000e6);
        vm.stopPrank();
        assertEq(freshLens.float(), 1_000e6, "lens float after a put");
        assertEq(freshLens.float(), fresh.aU(), "the lens and the core agree");
    }

    function test_float_matchesTheCoreAfterGenesis() public view {
        // The whole provision is drawn at genesis, so the float holds the
        // funded remainder and nothing else.
        assertEq(lens.float(), FLOAT_SIZE - PROVISION, "float after genesis");
        assertEq(lens.float(), metaVifi.maxDraw(), "the float IS the draw ceiling");
    }

    function test_books_matchTheRegistryEntry() public view {
        MetaVifi.Currency memory c = metaVifi.currency(ccy);
        assertEq(lens.sU(ccy), c.sU, "sU");
        assertEq(lens.hU(ccy), c.hU, "hU");
        assertEq(lens.qU(ccy), c.qU, "qU");
        assertEq(lens.bU(ccy), c.bU, "bU");
        assertEq(lens.zF(ccy), c.zF, "zF");
        assertEq(lens.zR(ccy), c.zR, "zR");
    }

    function test_books_areAliveAfterAGenesis() public view {
        // Definition 10's published state: the buffer arrives on the float leg
        // and the P6 deploy moves it straight to headroom, so H_U is ZERO
        // after a genesis and the hub getter is alive only through later
        // airlock passages. Q_U and B_U are empty at gamma = 0.
        assertGt(lens.sU(ccy), 0, "sU");
        assertEq(lens.hU(ccy), 0, "hU: Definition 10 leaves the buffer deployed");
        assertGt(lens.zF(ccy), 0, "zF");
        assertEq(lens.qU(ccy), 0, "qU: no fee at gamma = 0");
    }

    function test_eU_isTheFourTermSum() public view {
        assertEq(lens.eU(ccy), lens.sU(ccy) + lens.qU(ccy) + lens.bU(ccy) + lens.hU(ccy), "the escrow identity's terms");
        // Genesis books S_U = E_U = Delta^gen_U with H_U, Q_U and B_U empty,
        // so the escrow holds the whole provision after the P6 deploy.
        assertEq(lens.eU(ccy), PROVISION, "the escrow holds the provision");
    }

    function test_lens_revertsThroughTheCoreOnAnUnknownCurrency() public {
        bytes32 unknown = keccak256("UNKNOWN.v1");
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, unknown));
        lens.sU(unknown);
    }

    function test_lens_zeroCoreRefusesAtConstruction() public {
        vm.expectRevert(ViFiLensStorage.ZeroCore.selector);
        new ViFiLens(MetaVifi(address(0)));
    }

    function test_getters_gas() public {
        lens.float();
        vm.snapshotGasLastCall("ViFiLens.float");
        lens.sU(ccy);
        vm.snapshotGasLastCall("ViFiLens.sU");
        lens.eU(ccy);
        vm.snapshotGasLastCall("ViFiLens.eU");
        lens.zF(ccy);
        vm.snapshotGasLastCall("ViFiLens.zF");
        vm.snapshotValue("ViFiLens bytecode size", address(lens).code.length);
    }
}
