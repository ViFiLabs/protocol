// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {ForkFixture} from "./ForkFixture.sol";

import {Addresses} from "script/helpers/Addresses.sol";

import {MetaVifi} from "src/MetaVifi.sol";

import {ViFiFactory} from "src/ViFiFactory.sol";

import {ssAMMHook} from "src/hooks/ssAMMHook.sol";

import {ViFiLens} from "src/ViFiLens.sol";

import {IViFiLens} from "src/interfaces/IViFiLens.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";

import {Errors} from "src/utils/Errors.sol";

import {CoreLib} from "src/lib/CoreLib.sol";

import {ExitMath} from "src/math/ExitMath.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Differential suite for the read lens: every getter that restates a core figure is asserted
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

    /// @dev 2,000 over the provision, clearing the buffer floor (`navL() / 100`, 1,020 here) that
    /// `deployableFloat()` holds back at genesis. 1,000 over did not.
    uint256 internal constant FLOAT_SIZE = 102_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    // I_R, derived off-chain and NOT from the core:
    // O_R = NGN_GENESIS_RATE = 1333013410114905755951 (the fixture gate's genesis rate) and
    // I_R = O_R / 20.
    uint256 internal constant PREMIUM = 66650670505745287797;

    ssAMMHook internal hook;

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        // The float's 90% of the provision is drawn at genesis, so the float is funded
        // one dollar more to leave a non-zero remainder (and the Issuer's tenth, already paid in).
        fundUSDC(lp, FLOAT_SIZE);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), FLOAT_SIZE);
        metaVifi.putFloat(FLOAT_SIZE);
        vm.stopPrank();

        hook = _deployHookFor(SSAMM_A);
        ViFiFactory.CurrencyParams memory p = ViFiFactory.CurrencyParams({
            currencyName: "NGN",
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
            varqHook: address(_deployVARQHookFor()),
            vpammFee: VPAMM_FEE,
            vpammTickSpacing: VPAMM_TICK_SPACING,
            thetaMin: THETA_MIN
        });
        ccy = _admit(p);
        lens = new ViFiLens(metaVifi);
    }

    function test_core_isTheBoundCore() public view {
        assertEq(address(lens.metaVifi()), address(metaVifi));
    }

    function test_version_nonEmpty() public view {
        assertGt(bytes(lens.version()).length, 0);
    }

    function test_float_zeroOnFreshCoreAndMatchesAUEverywhere() public {
        MetaVifi fresh = _deployGovernedCore(RR_MAX);
        IViFiLens freshLens = new ViFiLens(fresh);
        assertEq(freshLens.float(), 0, "fresh core reads zero");

        fresh.setVault(lp);
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(fresh), 1_000e6);
        fresh.putFloat(1_000e6);
        vm.stopPrank();
        assertEq(freshLens.float(), 1_000e6, "lens float after a put");
        assertEq(freshLens.float(), fresh.aU(), "the lens and the core agree");
    }

    function test_float_matchesTheCoreAfterGenesis() public view {
        // The float's leg of the provision is drawn at genesis, so the float holds the funded
        // remainder and the Issuer's tenth, which the Issuer paid in.
        assertEq(lens.float(), FLOAT_SIZE - PROVISION + PROVISION / 10, "float after genesis");
        assertEq(lens.float(), metaVifi.maxDraw(), "the float IS the draw ceiling");
    }

    function test_idleUSDC_isTheCoresOwnUSDCBalance() public view {
        assertEq(lens.idleUSDC(), IERC20(Addresses.USDC).balanceOf(address(metaVifi)), "idle is the core's balance");
        assertGt(lens.idleUSDC(), 0, "genesis leaves idle USDC in the core");
    }

    /// @dev The read is a balance, not a ledger: a donation moves it and leaves the float where it was.
    function test_idleUSDC_aDonationRaisesItAndNotTheFloat() public {
        uint256 idleBefore = lens.idleUSDC();
        uint256 floatBefore = lens.float();
        fundUSDC(address(this), 1_000e6);
        IERC20(Addresses.USDC).transfer(address(metaVifi), 1_000e6);

        assertEq(lens.idleUSDC(), idleBefore + 1_000e6, "the donation shows in idle");
        assertEq(lens.float(), floatBefore, "and not in the float");
    }

    function test_books_matchTheRegistryEntry() public view {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        (uint256 sU, uint256 hU, uint256 qU, uint256 bU, uint256 zF, uint256 zR) = lens.books(ccy);
        assertEq(sU, c.sU, "sU");
        assertEq(hU, c.hU, "hU");
        assertEq(qU, c.qU, "qU");
        assertEq(bU, c.bU, "bU");
        assertEq(zF, c.zF, "zF");
        assertEq(zR, c.zR, "zR");
    }

    function test_books_areAliveAfterAGenesis() public view {
        // Definition 10's published state: the buffer arrives on the float leg
        // and the P6 deploy moves it straight to headroom, so H_U is ZERO
        // after a genesis and the hub book is alive only through later
        // airlock passages. Q_U and B_U are empty at gamma = 0.
        (uint256 sU, uint256 hU, uint256 qU,, uint256 zF,) = lens.books(ccy);
        assertGt(sU, 0, "sU");
        assertEq(hU, 0, "hU: Definition 10 leaves the buffer deployed");
        assertGt(zF, 0, "zF");
        assertEq(qU, 0, "qU: no fee at gamma = 0");
    }

    function test_eU_isTheFourTermSum() public view {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        assertEq(lens.eU(ccy), c.sU + c.qU + c.bU + c.hU, "the escrow identity's terms");
        // Genesis books S_U = E_U = Delta^gen_U with H_U, Q_U and B_U empty,
        // so the escrow holds the whole provision after the P6 deploy.
        assertEq(lens.eU(ccy), PROVISION, "the escrow holds the provision");
    }

    function test_cU_isThePurseIdentity() public view {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        uint256 sR = c.rt.totalSupply() / 1e12;
        assertEq(lens.cU(ccy), c.sU - sR, "C_U = S_U - S_R, off the supply itself");
        assertEq(lens.cU(ccy), PROVISION / 2, "which at this genesis is zeta*Delta^gen_U");
    }

    function test_oR_isTheBoundSource() public view {
        assertEq(lens.oR(ccy), metaVifi.currency(ccy).rateSource.rate(ccy), "O_R is the entry's own source");
    }

    function test_books_revertThroughTheCoreOnAnUnknownCurrency() public {
        bytes32 unknown = keccak256("UNKNOWN.v1");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, unknown));
        lens.books(unknown);
    }

    function test_derivedGetters_revertThroughTheLensOnAnUnknownCurrency() public {
        bytes32 unknown = keccak256("UNKNOWN.v1");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, unknown));
        lens.cU(unknown);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, unknown));
        lens.oR(unknown);
    }

    /// @dev The ratios and pause reads the core used to expose. The lens restates them and
    /// `ForkFixture` restates them independently, so this is the differential that keeps the two
    /// honest.
    function test_derivedGetters_matchTheFixturesRestatement() public view {
        assertEq(lens.pR(ccy), _pR(metaVifi, ccy), "pR");
        assertEq(lens.rho(ccy), _rho(metaVifi, ccy), "rho");
        assertEq(lens.dMark(ccy), _dMark(metaVifi, ccy), "dMark");
        assertEq(lens.rr(ccy), _rr(metaVifi, ccy), "rr");
        assertFalse(lens.isPausedGlobal(), "the singleton is not stopped");
        assertFalse(lens.isPaused(ccy), "and neither is the VFE");
    }

    /// @dev Answers the hook's price pair for the currency's vpAMM pool with `reserve0` and `reserve1`, in key order.
    function _setPriceReserves(uint256 reserve0, uint256 reserve1) internal {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        vm.mockCall(
            address(c.vpammKey.hooks),
            abi.encodeCall(IvpAMMHook.priceReserves, (PoolIdLibrary.toId(c.vpammKey))),
            abi.encode(reserve0, reserve1)
        );
    }

    /// @dev Answers the registry read with the entry's token order set to `ftIsCurrency0`. The lens takes the
    /// order and the pool price from those two reads only, so this puts both orders on the one pool.
    function _withTokenOrder(bool ftIsCurrency0) internal {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        c.ftIsCurrency0 = ftIsCurrency0;
        vm.mockCall(address(metaVifi), abi.encodeCall(metaVifi.currency, (ccy)), abi.encode(c));
    }

    /// @dev With one wei of fiat against the largest redemption reserve the price is under one WAD quantum. It
    /// rounds up to one wei in either token order, never to zero, so the street price stays a positive number.
    /// The values are fixed literals, so the test does not restate the formula.
    function test_rho_atTheLowestPriceRoundsUpToOneWei_ftFirst() public {
        _withTokenOrder(true);
        _setPriceReserves(1, type(uint128).max);

        assertEq(lens.rho(ccy), 1, "rho");
        assertEq(lens.dMark(ccy), lens.pR(ccy) + 1, "dMark");
        assertEq(lens.otcDesk(ccy).sLive, lens.pR(ccy) + 1, "otcDesk reads the same street price");
    }

    function test_rho_atTheLowestPriceRoundsUpToOneWei_ftSecond() public {
        _withTokenOrder(false);
        _setPriceReserves(type(uint128).max, 1);

        assertEq(lens.rho(ccy), 1, "rho");
        assertEq(lens.dMark(ccy), lens.pR(ccy) + 1, "dMark");
        assertEq(lens.otcDesk(ccy).sLive, lens.pR(ccy) + 1, "otcDesk reads the same street price");
    }

    /// @dev With the largest fiat reserve against one wei of redemption token the price is the fiat reserve in
    /// WAD, in either token order, and the lens answers it without overflow.
    function test_rho_atTheHighestPriceIsTheFiatReserveInWad() public {
        uint256 expected = 340_282_366_920_938_463_463_374_607_431_768_211_455e18;

        _withTokenOrder(true);
        _setPriceReserves(type(uint128).max, 1);
        assertEq(lens.rho(ccy), expected, "rho, fiat token first");
        assertEq(lens.dMark(ccy), lens.pR(ccy) + expected, "dMark, fiat token first");

        _withTokenOrder(false);
        _setPriceReserves(1, type(uint128).max);
        assertEq(lens.rho(ccy), expected, "rho, fiat token second");
        assertEq(lens.otcDesk(ccy).sLive, lens.pR(ccy) + expected, "otcDesk reads the same street price");
    }

    /// @dev A closed currency, through canon's governance door: a Guardian co-sign on record, then
    /// the Curator's declaration through the keeper, which is the only route a test may take to
    /// the terminal state (AGENTS.md section 11).
    function _closeTheCurrency() internal {
        address guardian = makeAddr("guardian");
        address curator = makeAddr("curator");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
        vm.prank(guardian);
        metaVifi.cosignTermination(ccy);
        vm.prank(curator);
        keeper.declareTermination(ccy);
        assertTrue(metaVifi.currency(ccy).terminated, "the currency is closed");
    }

    /// @dev THE LENS ANSWERS FOR A CLOSED CURRENCY BY NAME, NEVER BY PANIC. The touch cancels every
    /// parked R (ruling 2026-10-08), so `S_R` is the pool's stranded wei: a ratio over it is either
    /// a division by zero or a number about dust. Each getter takes the honest answer instead --
    /// the purse is zero because the escrow is the user claim and not the Vault's, the mark is the
    /// lock every claim settles at, `RR` keeps its documented no-supply sentinel, and the two rates
    /// that only a live venue has refuse by the core's own `Core__CurrencyTerminated`.
    function test_derivedGetters_answerByNameOnAClosedCurrency() public {
        _closeTheCurrency();
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        assertGt(c.sU, 0, "not vacuous: the escrow holds a real user claim the purse identity would misread");
        assertLt(c.rt.totalSupply(), 1e12, "and S_R is under one raw unit");

        assertEq(lens.cU(ccy), 0, "cU: the closed escrow is the user claim, not a purse");
        assertEq(lens.dMark(ccy), c.lockedD, "dMark: the lock the claims settle at");
        assertEq(lens.rr(ccy), type(uint256).max, "rr: escrow over no redemption supply");
        assertEq(lens.eU(ccy), c.sU + c.qU + c.bU + c.hU, "eU is still the four-term escrow");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, ccy));
        lens.pR(ccy);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, ccy));
        lens.lambda(ccy);
    }

    function test_lens_zeroCoreRefusesAtConstruction() public {
        vm.expectRevert(Errors.Lens__ZeroMetaVifi.selector);
        new ViFiLens(MetaVifi(address(0)));
    }

    /// @dev The capacity reads moved off the core. Their deep differential lives where a forced realization is
    /// driven (`Realization`, `Termination`, `Depth`); here the suite pins the wiring they rest on.
    function test_liquidCapacity_isZeroOnAClosedCurrencyAndTheSumFollows() public {
        assertGt(lens.liquidCapacity(ccy), 0, "not vacuous: a live entry has capacity");
        _closeTheCurrency();
        assertEq(lens.liquidCapacity(ccy), 0, "the closed entry has none");
        assertEq(lens.liquidCapacityTotal(), 0, "and the registry sum agrees");
    }

    /// @dev The total is a loop, not a stored figure: with one entry it is that entry's own read.
    function test_liquidCapacityTotal_isTheSumOfTheRegistry() public view {
        assertEq(lens.liquidCapacityTotal(), lens.liquidCapacity(ccy), "one entry, one term");
    }

    function test_relocatedGetters_revertThroughTheCoreOnAnUnknownCurrency() public {
        bytes32 unknown = keccak256("UNKNOWN.v1");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, unknown));
        lens.liquidCapacity(unknown);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, unknown));
        lens.realizationShare(unknown);
    }

    /// @dev A backed registry asks for nothing: the read refuses with the driver's own error instead of
    /// answering a zero share, so a caller can tell "no loss" from "no demand on this entry".
    function test_realizationShare_refusesWhileTheVaultClaimCoversTheLoss() public {
        vm.expectPartialRevert(Errors.Core__ForcedRealizationNotRequired.selector);
        lens.realizationShare(ccy);
    }

    /// @dev The band terminateAt accepts, restated from the pool's reserves: the protocol rate up to the circulating
    /// fiat over what an exit of all of it buys, rounded up. The spot is the other doors' lock
    function test_terminationBand_matchesTheFixturesRestatement() public view {
        (uint256 lo, uint256 spot, uint256 hi, bool lossPending, bool venueSilent) = lens.terminationBand(ccy);
        assertEq(lo, _pR(metaVifi, ccy), "the bottom is the protocol rate");
        assertEq(spot, _dMark(metaVifi, ccy), "the spot is pR + rho");
        assertEq(hi, _restatedTop(lo), "the top");
        assertGe(hi, spot, "the spot is inside the band");
        assertLe(lo, spot, "and above its bottom");
        assertFalse(lossPending, "no loss stands on a backed core");
        assertFalse(venueSilent, "every venue answers");
    }

    /// @dev The circulating fiat over the redemption tokens an exit of all of it buys, rounded up. Its own frame
    /// keeps the test under the stack limit of the unoptimized coverage build.
    function _restatedTop(uint256 pR) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        (uint256 xR, uint256 yF) = CoreLib.reservesAt(c.vpammKey, c.ftIsCurrency0);
        uint256 wF = c.ft.totalSupply() - yF - c.zF;
        return Math.mulDiv(wF, 1e18, ExitMath.optimalR(wF, xR, yF, pR), Math.Rounding.Ceil);
    }

    /// @dev With no redemption tokens in the pool an exit buys nothing, and the top is the spot
    function test_terminationBand_aPoolWithNoRedemptionTokensTopsAtTheSpot() public {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        vm.mockCall(
            address(c.vpammKey.hooks),
            abi.encodeCall(IvpAMMHook.reserves, (PoolIdLibrary.toId(c.vpammKey))),
            abi.encode(uint256(0), uint256(0))
        );
        (, uint256 spot, uint256 hi,,) = lens.terminationBand(ccy);
        assertEq(hi, spot, "the top is the spot");
    }

    function test_terminationBand_refusesAClosedAndAnUnknownCurrency() public {
        bytes32 unknown = keccak256("UNKNOWN.v1");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, unknown));
        lens.terminationBand(unknown);
        _closeTheCurrency();
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, ccy));
        lens.terminationBand(ccy);
    }

    function test_getters_gas() public {
        lens.float();
        vm.snapshotGasLastCall("ViFiLens.float");
        lens.idleUSDC();
        vm.snapshotGasLastCall("ViFiLens.idleUSDC");
        lens.books(ccy);
        vm.snapshotGasLastCall("ViFiLens.books");
        lens.eU(ccy);
        vm.snapshotGasLastCall("ViFiLens.eU");
        lens.cU(ccy);
        vm.snapshotGasLastCall("ViFiLens.cU");
        lens.oR(ccy);
        vm.snapshotGasLastCall("ViFiLens.oR");
        lens.pR(ccy);
        vm.snapshotGasLastCall("ViFiLens.pR");
        lens.rho(ccy);
        vm.snapshotGasLastCall("ViFiLens.rho");
        lens.dMark(ccy);
        vm.snapshotGasLastCall("ViFiLens.dMark");
        lens.rr(ccy);
        vm.snapshotGasLastCall("ViFiLens.rr");
        lens.lambda(ccy);
        vm.snapshotGasLastCall("ViFiLens.lambda");
        lens.isPausedGlobal();
        vm.snapshotGasLastCall("ViFiLens.isPausedGlobal");
        lens.isPaused(ccy);
        vm.snapshotGasLastCall("ViFiLens.isPaused");
        lens.liquidCapacity(ccy);
        vm.snapshotGasLastCall("ViFiLens.liquidCapacity");
        lens.liquidCapacityTotal();
        vm.snapshotGasLastCall("ViFiLens.liquidCapacityTotal");
        vm.snapshotValue("ViFiLens bytecode size", address(lens).code.length);
    }
}
