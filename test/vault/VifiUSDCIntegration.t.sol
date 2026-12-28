// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ICoreState} from "src/interfaces/core/ICoreState.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";

contract VifiUSDCIntegrationTest is ForkFixture {
    MetaVifi internal metaVifi;
    ViFiLens internal lens;
    ERC4626Adapter internal adapter;

    function setUp() public override {
        super.setUp();
        metaVifi = _deployGovernedCore(RR_MAX);
        lens = new ViFiLens(metaVifi);
        adapter = new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        metaVifi.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);
    }

    function _fillFloat() internal {
        metaVifi.setVault(lp);
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), type(uint256).max);
        metaVifi.putFloat(1_000e6);
        vm.stopPrank();
        metaVifi.deployIdle(address(adapter), 500e6);
    }

    function _loss(uint256 assets) internal {
        vm.mockCall(
            address(adapter.vault()),
            abi.encodeWithSelector(IERC4626.previewRedeem.selector),
            abi.encode(aycValueOf(metaVifi) - assets)
        );
    }

    function test_reserveFloat_liveLossLimitsFundingBeforeMark() public {
        _fillFloat();
        _loss(300e6);
        uint256 max = metaVifi.maxDraw();
        vm.prank(lp);
        assertEq(metaVifi.reserveFloat(type(uint256).max), max);
        (uint256 reserved, uint256 backing, bool marked) = metaVifi.vaultLiquidity();
        assertEq(reserved, max);
        assertEq(backing, max);
        assertFalse(marked);
        assertEq(lens.unreservedFloat(), 0);
    }

    function test_releaseFloat_releasesOnlyTheReservation() public {
        _fillFloat();
        vm.startPrank(lp);
        metaVifi.reserveFloat(400e6);
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(metaVifi));
        uint256 floatBefore = metaVifi.aU();
        metaVifi.releaseFloat(100e6);
        vm.stopPrank();
        assertEq(metaVifi.aResU(), 300e6);
        assertEq(metaVifi.aU(), floatBefore);
        assertEq(IERC20(Addresses.USDC).balanceOf(address(metaVifi)), idle);
        assertEq(lens.unreservedFloat(), metaVifi.maxDraw() - 300e6);
    }

    function test_releaseFloat_rejectsUnboundCallerAndExcess() public {
        _fillFloat();
        vm.expectRevert(Errors.Core__NotVault.selector);
        metaVifi.releaseFloat(1);
        vm.prank(lp);
        metaVifi.reserveFloat(100e6);
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__ReleaseExceedsReserve.selector, 100e6 + 1, 100e6));
        metaVifi.releaseFloat(100e6 + 1);
        assertEq(metaVifi.aResU(), 100e6);
    }

    /// @dev Ruled 2026-10-06: the reservation is the Vault's last stage. Stage 1 takes only the
    /// 100 of unreserved float; with no currency registered that is the whole Vault claim, so the
    /// other 200 is past it, stays unbooked, and holds the reservation's draw back until
    /// custody returns. A top-up restores the backing; the impairment stays on the books as
    /// unbooked, so fulfilment stays shut until stages 4 and 5 exist.
    function test_reserveFloat_lossAndRecoveryKeepNominalPromise() public {
        _fillFloat();
        vm.prank(lp);
        metaVifi.reserveFloat(900e6);
        _loss(300e6);
        keeper.markYield();
        assertEq(metaVifi.aResU(), 900e6, "the loss took none of the reservation");
        assertEq(metaVifi.aU(), metaVifi.aResU(), "stage 1 took only the unreserved float");
        (, uint256 heldBack,) = metaVifi.vaultLiquidity();
        assertApproxEqAbs(heldBack, 700e6, 1, "the 200 past the Vault claim holds the reservation's draw back");
        assertEq(lens.unreservedFloat(), 0);
        assertEq(metaVifi.deployableFloat(), 0);
        vm.prank(lp);
        assertEq(metaVifi.reserveFloat(1e6), 0);
        (uint256 reserved, uint256 short,) = metaVifi.vaultLiquidity();
        uint256 deficit = reserved - short;
        fundUSDC(lp, deficit);
        vm.prank(lp);
        metaVifi.putFloat(deficit);
        (uint256 reservedAfter, uint256 backing, bool marked) = metaVifi.vaultLiquidity();
        assertEq(backing, reservedAfter, "custody backs the whole reservation again");
        assertFalse(marked, "the shortfall past the Vault claim is still unbooked");
    }

    function test_deployIdle_markedLossPreservesNominalReservations() public {
        _fillFloat();
        vm.prank(lp);
        metaVifi.reserveFloat(900e6);
        _loss(300e6);
        keeper.markYield();
        uint256 floatBefore = metaVifi.aU();
        uint256 reservedBefore = metaVifi.aResU();
        assertEq(reservedBefore, floatBefore, "the loss spared the reservation and took the free float");

        // The venue's quote stays at the marked loss, so the deposit is credited nothing and the adapter refuses it
        // before the core can charge the reserved float.
        vm.expectRevert(abi.encodeWithSelector(Errors.AYCAdapter__DepositFrictionExceeded.selector, 1e6, 1e6));
        metaVifi.deployIdle(address(adapter), 1e6);

        assertEq(metaVifi.aU(), floatBefore);
        assertEq(metaVifi.aResU(), reservedBefore);
    }

    /// @dev A deposit of two raw units is inside the adapter's tolerance, so the adapter takes it. The venue's quote
    /// stays at the marked loss, so the whole deposit is friction, and the core refuses to charge it to a float that
    /// the reservation holds.
    function test_deployIdle_toleratedFrictionCannotChargeTheReservedFloatAfterAMarkedLoss() public {
        _fillFloat();
        vm.prank(lp);
        metaVifi.reserveFloat(900e6);
        _loss(300e6);
        keeper.markYield();
        uint256 floatBefore = metaVifi.aU();
        uint256 reservedBefore = metaVifi.aResU();
        assertEq(reservedBefore, floatBefore, "the loss spared the reservation and took the free float");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__FrictionExceedsFloat.selector, 2, 0));
        metaVifi.deployIdle(address(adapter), 2);

        assertEq(metaVifi.aU(), floatBefore);
        assertEq(metaVifi.aResU(), reservedBefore);
    }

    function test_fulfillEpoch_realCoreRequiresLossMark() public {
        VifiUSDC vault = new VifiUSDC(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        vault.deposit(1_000e6, lp);
        vault.requestRedeem(100e18, lp, lp);
        vm.stopPrank();
        metaVifi.deployIdle(address(adapter), 500e6);
        _loss(300e6);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.fulfillEpoch();
        keeper.markYield();
        vault.fulfillEpoch();
        (,,, uint256 price, uint256 obligation,) = vault.epochAt(1);
        assertApproxEqAbs(price, 0.7e18, 2e9);
        assertApproxEqAbs(obligation, 70e6, 1);
    }

    function test_claim_realCoreSuspendsImpairedReservations() public {
        VifiUSDC vault = new VifiUSDC(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        vault.deposit(1_000e6, lp);
        vault.requestRedeem(900e18, lp, lp);
        vm.stopPrank();
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        metaVifi.deployIdle(address(adapter), 500e6);
        _loss(300e6);
        assertEq(vault.maxRedeem(lp), 0, "custody bound applies before the mark");
        keeper.markYield();
        assertEq(metaVifi.aResU(), metaVifi.aU(), "the loss spared the reservation and took the free float");
        assertEq(vault.maxRedeem(lp), 0, "custody past the Vault claim still holds the claim back");
        assertEq(vault.fund(), 0, "no subtraction panic after a loss");
        assertEq(lens.unreservedFloat(), 0);
        assertEq(metaVifi.deployableFloat(), 0);
    }

    /// @dev The last claim, with the float wholly reserved and the dollars in the PSM3 venue, used to
    /// revert with `Core__FrictionExceedsFloat`. It now pays the claim less the venue's
    /// rounding, and the books stay square. 5,000e6 is a measured 1-unit PSM3 rounding on this fixture.
    function test_redeem_theLastClaimPaysLessTheVenueFrictionInsteadOfReverting() public {
        SusdsAdapter susds = new SusdsAdapter(address(metaVifi), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, 2_000);
        _listAboveTheRamp(
            metaVifi,
            address(susds),
            DataTypes.AdmissionParams(
                1_000_000e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        VifiUSDC vault = new VifiUSDC(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        fundUSDC(lp, 5_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        uint256 shares = vault.deposit(5_000e6, lp);
        vm.stopPrank();
        metaVifi.deployIdle(address(susds), metaVifi.deployableFloat());

        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        assertEq(metaVifi.aResU(), metaVifi.aU(), "the claim reserves the whole float");

        uint256 owed = vault.maxWithdraw(lp);
        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);

        uint256 received = IERC20(Addresses.USDC).balanceOf(lp) - before;
        assertLt(received, owed, "not vacuous: the venue's rounding was withheld");
        assertGe(received, owed - 10, "and it stays within the cap");
        assertEq(metaVifi.aU(), 0, "the float is empty");
    }

    /// @dev The vault bound to the core, ready for a deposit.
    function _openVault() internal returns (VifiUSDC vault) {
        vault = new VifiUSDC(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));
    }

    function _deposit(VifiUSDC vault, uint256 assets) internal returns (uint256 shares) {
        fundUSDC(lp, assets);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        shares = vault.deposit(assets, lp);
        vm.stopPrank();
    }

    /// @dev Queues every share and prices the epoch, which reserves the whole float for the claim.
    function _queueAndFulfill(VifiUSDC vault, uint256 shares) internal {
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
    }

    /// @dev A venue whose part pull loses more than the adapter allows is refused there. The core then
    /// empties the venue in one pull that closes the position and loses nothing, so the claimant is
    /// paid in full and the venue's rounding never reaches the claim.
    function test_redeem_aVenueLossPastTheAdapterBoundIsRefusedAndTheVenueEmptiedInFull() public {
        FaultyAYCAdapter lossy = new FaultyAYCAdapter(address(metaVifi), Addresses.USDC);
        _listAboveTheRamp(
            metaVifi,
            address(lossy),
            DataTypes.AdmissionParams(
                1_000_000e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        VifiUSDC vault = _openVault();
        uint256 shares = _deposit(vault, 5_000e6);
        metaVifi.deployIdle(address(lossy), metaVifi.deployableFloat());
        _queueAndFulfill(vault, shares);

        // A donation to the core makes the claim pull less than the venue holds, so the first pull is a part pull.
        uint256 donation = 100;
        deal(Addresses.USDC, address(metaVifi), IERC20(Addresses.USDC).balanceOf(address(metaVifi)) + donation);
        lossy.setWithdrawalLoss(11);
        lossy.setLossSparesFullPull(true);
        uint256 owed = vault.maxWithdraw(lp);
        uint256 live = lossy.valuationInUSDC();
        uint256 partPull = owed - IERC20(Addresses.USDC).balanceOf(address(metaVifi));
        assertLt(partPull, live, "fixture: the first pull leaves the position open");
        vm.expectCall(address(lossy), abi.encodeCall(lossy.withdrawExact, (partPull, address(metaVifi))));
        vm.expectCall(address(lossy), abi.encodeCall(lossy.withdrawExact, (live, address(metaVifi))));

        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);

        assertEq(IERC20(Addresses.USDC).balanceOf(lp) - before, owed, "the claim is paid in full");
        assertEq(lossy.principal(), 0, "the venue was emptied");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(lossy)), 0, "and holds nothing");
        assertEq(metaVifi.aU(), 0, "the float is empty");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(metaVifi)), donation, "only the donation is left idle");
    }

    /// @dev A venue that loses on the full pull as well cannot pay, so the claim reverts with the venue's
    /// reason instead of charging the claimant.
    function test_redeem_aVenueThatAlsoLosesOnTheFullPullCannotPay() public {
        FaultyAYCAdapter lossy = new FaultyAYCAdapter(address(metaVifi), Addresses.USDC);
        _listAboveTheRamp(
            metaVifi,
            address(lossy),
            DataTypes.AdmissionParams(
                1_000_000e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        VifiUSDC vault = _openVault();
        uint256 shares = _deposit(vault, 5_000e6);
        metaVifi.deployIdle(address(lossy), metaVifi.deployableFloat());
        _queueAndFulfill(vault, shares);

        deal(Addresses.USDC, address(metaVifi), IERC20(Addresses.USDC).balanceOf(address(metaVifi)) + 100);
        lossy.setWithdrawalLoss(11);
        vm.prank(lp);
        vm.expectPartialRevert(Errors.Core__VenueCannotPay.selector);
        vault.redeem(shares, lp, lp);
        assertGt(lossy.principal(), 0, "the refused claim left the position untouched");
    }

    /// @dev The adapter lets each part pull lose two units, and a venue pays a claim at most once per payout (a
    /// venue that refused is asked again only in the retry, a venue that paid is not asked again, and the
    /// full-pull fallback loses none), so a claim loses at most two units a venue. The listing bound admits two
    /// venues, so at most four raw units are withheld, under the vault's cap of ten: Vault__ClaimFrictionTooHigh cannot be
    /// reached through the number of venues
    function test_redeem_aLossOnEachPartPullIsWithheld() public {
        uint256 venueCount = 2;
        uint256 lossPerPull = 2; // the adapter's withdrawal tolerance
        VifiUSDC vault = _openVault();
        uint256 shares = _deposit(vault, 6_000e6);
        // The fixture's empty Prime venue leaves, so two venues fit the bound with room to double
        metaVifi.delistAdapter(address(adapter));
        FaultyAYCAdapter[] memory venues = new FaultyAYCAdapter[](venueCount);
        uint256 perVenue = metaVifi.deployableFloat() / venueCount;
        for (uint256 i = 0; i < venueCount; i++) {
            venues[i] = new FaultyAYCAdapter(address(metaVifi), Addresses.USDC);
            _listAboveTheRamp(
                metaVifi,
                address(venues[i]),
                DataTypes.AdmissionParams(
                    perVenue, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
                )
            );
            metaVifi.deployIdle(address(venues[i]), perVenue);
        }
        _queueAndFulfill(vault, shares);

        // The first venue can pay 2,500e6 now, and the donation leaves the second a part pull too.
        uint256 liquidity = 2_500e6;
        deal(Addresses.USDC, address(metaVifi), IERC20(Addresses.USDC).balanceOf(address(metaVifi)) + 500e6);
        uint256 owed = vault.maxWithdraw(lp);
        uint256 lastPull = owed - IERC20(Addresses.USDC).balanceOf(address(metaVifi)) - (venueCount - 1) * liquidity;
        assertLt(lastPull, perVenue, "fixture: every pull leaves its position open");
        for (uint256 i = 0; i < venueCount; i++) {
            if (i != venueCount - 1) venues[i].setLiquidityCap(liquidity);
            venues[i].setWithdrawalLoss(lossPerPull);
        }

        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);
        assertEq(
            owed - (IERC20(Addresses.USDC).balanceOf(lp) - before),
            venueCount * lossPerPull,
            "the loss of each pull is withheld"
        );
    }

    /// @dev A whole lifecycle at the COMMITTED `[vault_fees]` row, on the real
    /// core. Both fees land in the purse at exactly their rate of what they were charged on, the
    /// claimant receives the net, and the singleton backing bound holds at every step.
    function test_committedFeeRow_lifecycleBooksBothFeesAndPaysTheNet() public {
        (uint16 entry, uint16 exit_, uint16 mgmt, uint16 perf) = Deploy.vaultFees(vm.readFile("config.toml"));
        assertEq(entry, 25, "fixture: the committed entry fee");
        assertEq(exit_, 25, "fixture: the committed exit fee");

        VifiUSDC vault = new VifiUSDC(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        VifiGovernance(metaVifi.governance()).bindVault(address(vault));
        vault.setFees(entry, exit_, mgmt, perf);

        uint256 deposit = 10_000e6;
        fundUSDC(lp, deposit);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        uint256 shares = vault.deposit(deposit, lp);
        vm.stopPrank();
        uint256 entryFee = (deposit * entry) / 10_000;
        assertEq(metaVifi.tU(), entryFee, "the entry fee is 25 bps of the gross deposit");
        _assertBacked("after the deposit");

        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();

        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        uint256 exitFee = metaVifi.tU() - entryFee;
        assertEq(paid, obligation, "the epoch is funded");
        assertEq(vault.pendingManagerFees(), 0, "and every fee is booked");
        assertApproxEqAbs(exitFee, ((obligation + exitFee) * exit_) / 10_000, 1, "the exit fee is 25 bps of the gross");
        _assertBacked("after the strike");

        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        uint256 claim = vault.maxRedeem(lp);
        vm.prank(lp);
        vault.redeem(claim, lp, lp);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp) - before, obligation, "the claimant receives the net");
        _assertBacked("after the claim");
    }

    /// @dev Canon's singleton bound with the purse live, `A_U + T_U <= value(USDC) + value(AYC)`;
    /// no currency is registered here, so there is no escrow term.
    function _assertBacked(string memory when) internal view {
        uint256 booked = metaVifi.aU() + metaVifi.tU();
        uint256 backing = IERC20(Addresses.USDC).balanceOf(address(metaVifi)) + aycValueOf(metaVifi);
        assertLe(booked, backing, string.concat("M_U <= value(AUM) ", when));
    }
}

/// @notice The vault's previews against its calls on the real core, with one currency admitted so a venue's
/// gain books, and venues listed that a test can fund, load with a gain, lose from, silence or close
contract VifiUSDCPreviewIntegrationTest is ForkFixture {
    // The shortest freeze window a listing admits: the Curator longest delay plus the write-down lead.
    uint256 internal constant FREEZE_FLOOR = 4 days;
    uint256 internal constant FLOAT = 400_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant VENUE_CAP = 150_000e6;
    uint256 internal constant DEPLOYED = 100_000e6;
    uint256 internal constant ASSETS = 10_000e6;
    uint256 internal constant SHARES = 10_000e18;
    // A gain inside what one mark may book for a venue of half the deployed size after a week, at the listed rate
    uint256 internal constant GAIN = 150e6;
    uint256 internal constant LOSS = 90e6;

    // The widest relative gap a preview may leave to its call where the mark books less than the venues
    // show, WAD. The cases below leave under 0.3%; the double count was over 19%.
    uint256 internal constant PREVIEW_GAP = 0.003e18;

    MetaVifi internal metaVifi;
    VifiUSDC internal vault;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;
    address internal buyer = makeAddr("previewBuyer");

    function setUp() public override {
        super.setUp();
        metaVifi = _deployGovernedCore(RR_MAX);
        vault = new VifiUSDC(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        governance.bindVault(address(vault));
        ViFiFactory factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), FLOAT);
        vault.deposit(FLOAT, lp);
        vm.stopPrank();
        _createCurrency();

        first = _listFaulty(7 days);
        second = _listFaulty(7 days);
    }

    function _createCurrency() internal returns (bytes32) {
        address rateSource = _gateFor("NGN");
        ssAMMHook hook = _deployHookFor(1_000);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    /// @dev A venue whose value is its USDC balance, so a test gives it a gain by funding it and a loss by
    /// draining it
    function _listFaulty(uint256 freezeWindow) internal returns (FaultyAYCAdapter venue) {
        venue = new FaultyAYCAdapter(address(metaVifi), Addresses.USDC);
        _listAboveTheRamp(
            metaVifi,
            address(venue),
            DataTypes.AdmissionParams(
                VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, freezeWindow, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }

    function _gain(FaultyAYCAdapter venue, uint256 amount) internal {
        fundUSDC(address(venue), IERC20(Addresses.USDC).balanceOf(address(venue)) + amount);
    }

    /// @dev The wait that lets a mark book a gain inside the rate allowance. The preview counts the whole unmarked
    /// gain and the mark books up to the allowance, so a preview equals its call only when the gain fits
    function _wait() internal {
        vm.warp(vm.getBlockTimestamp() + 7 days);
    }

    /// @dev What one mark may book for a venue of `base` after a week at the listed rate
    function _weekAllowance(uint256 base) internal pure returns (uint256) {
        return Math.mulDiv(base, TEST_GAIN_RATE_BPS * 7 days, 10_000 * 365 days);
    }

    /// @dev What previewDeposit and previewMint quote for ASSETS and SHARES now
    function _quotes() internal view returns (uint256 shares, uint256 assets) {
        return (vault.previewDeposit(ASSETS), vault.previewMint(SHARES));
    }

    /// @dev What a deposit of ASSETS mints and what a mint of SHARES costs, each from the same state
    function _calls() internal returns (uint256 minted, uint256 paid) {
        fundUSDC(buyer, 100_000_000e6);
        vm.startPrank(buyer);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        uint256 snap = vm.snapshotState();
        minted = vault.deposit(ASSETS, buyer);
        vm.revertToState(snap);
        paid = vault.mint(SHARES, buyer);
        vm.revertToState(snap);
        vm.stopPrank();
    }

    function _assertEqualToTheCalls(string memory when) internal {
        (uint256 quotedShares, uint256 quotedAssets) = _quotes();
        (uint256 minted, uint256 paid) = _calls();
        assertEq(quotedShares, minted, string.concat("previewDeposit equals deposit ", when));
        assertEq(quotedAssets, paid, string.concat("previewMint equals mint ", when));
    }

    /// @dev The preview never promises more than the call, and where the mark books less than the venues
    /// show it stays within PREVIEW_GAP of it
    function _assertOnTheSafeSide(string memory when) internal {
        (uint256 quotedShares, uint256 quotedAssets) = _quotes();
        (uint256 minted, uint256 paid) = _calls();
        assertLe(quotedShares, minted, string.concat("previewDeposit <= deposit ", when));
        assertGe(quotedAssets, paid, string.concat("previewMint >= mint ", when));
        assertApproxEqRel(quotedShares, minted, PREVIEW_GAP, string.concat("previewDeposit is close ", when));
        assertApproxEqRel(quotedAssets, paid, PREVIEW_GAP, string.concat("previewMint is close ", when));
    }

    function test_previews_equalTheCallsWithNothingDeployed() public {
        _assertEqualToTheCalls("with nothing deployed");
    }

    /// @dev The float the Allocator deploys is already in the NAV, so it adds nothing to a preview
    function test_previews_equalTheCallsWithAFundedVenue() public {
        metaVifi.deployIdle(address(first), DEPLOYED);
        assertEq(first.valuationInUSDC(), DEPLOYED, "fixture: the venue holds the deployed float");
        _assertEqualToTheCalls("with a funded venue");
    }

    /// @dev Venues that burn all their gas no longer stop the previews: each valuation read costs the read cap,
    /// the burners add nothing to the quote, and the call finishes under the transaction gas cap
    function test_previews_surviveVenuesThatBurnAllTheirGas() public {
        metaVifi.delistAdapter(address(second));
        metaVifi.deployIdle(address(first), DEPLOYED);
        uint256 before_ = vault.previewDeposit(ASSETS);
        for (uint256 i = 0; i < 1; i++) {
            GasScriptedVenue burner = new GasScriptedVenue(address(metaVifi), Addresses.USDC);
            _listAboveTheRamp(
                metaVifi,
                address(burner),
                DataTypes.AdmissionParams(
                    VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
                )
            );
            metaVifi.deployIdle(address(burner), DEPLOYED / 4);
            burner.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Burn, 0);
        }
        (bool ok, bytes memory ret) =
            address(vault).call{gas: 16_777_216}(abi.encodeCall(vault.previewDeposit, (ASSETS)));
        assertTrue(ok, "previewDeposit finishes with a burner listed");
        assertEq(abi.decode(ret, (uint256)), before_, "the burner adds nothing to the quote");
    }

    /// @dev The preview reads each venue under that venue's own read cap: a venue whose valuation costs more than
    /// the suite cap but less than its raised cap still shows its gain in the quote
    function test_previews_readAVenueUnderItsOwnCap() public {
        metaVifi.delistAdapter(address(second));
        metaVifi.deployIdle(address(first), DEPLOYED);
        GasScriptedVenue heavy = new GasScriptedVenue(address(metaVifi), Addresses.USDC);
        _listAboveTheRamp(
            metaVifi,
            address(heavy),
            DataTypes.AdmissionParams(VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, 340_000, TEST_WRITE_GAS)
        );
        metaVifi.deployIdle(address(heavy), DEPLOYED / 4);
        uint256 quoteBefore = vault.previewDeposit(ASSETS);

        fundUSDC(address(heavy), IERC20(Addresses.USDC).balanceOf(address(heavy)) + GAIN);
        heavy.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, 320_000);
        assertLt(vault.previewDeposit(ASSETS), quoteBefore, "the venue's gain is in the quote");
    }

    /// @dev The same venue at the suite cap is not read past it: its valuation costs more than that cap, so its
    /// gain stays out of the quote. The raised cap above is what lets the gain in, not a larger shared read limit
    function test_previews_aVenueAtTheDefaultCapIsNotReadPastIt() public {
        metaVifi.delistAdapter(address(second));
        metaVifi.deployIdle(address(first), DEPLOYED);
        GasScriptedVenue heavy = new GasScriptedVenue(address(metaVifi), Addresses.USDC);
        _listAboveTheRamp(
            metaVifi,
            address(heavy),
            DataTypes.AdmissionParams(
                VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        metaVifi.deployIdle(address(heavy), DEPLOYED / 4);
        uint256 quoteBefore = vault.previewDeposit(ASSETS);

        fundUSDC(address(heavy), IERC20(Addresses.USDC).balanceOf(address(heavy)) + GAIN);
        heavy.script(IBaseAYCAdapter.valuationInUSDC.selector, GasScriptedVenue.Mode.Spend, 320_000);
        assertEq(vault.previewDeposit(ASSETS), quoteBefore, "the gain is out of the quote at the suite cap");
    }

    function test_previews_equalTheCallsWithAFundedPrimeVenue() public {
        metaVifi.delistAdapter(address(second));
        ERC4626Adapter prime = new ERC4626Adapter(address(metaVifi), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        _listAboveTheRamp(
            metaVifi,
            address(prime),
            DataTypes.AdmissionParams(
                VENUE_CAP, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        metaVifi.deployIdle(address(prime), DEPLOYED);
        assertGt(prime.valuationInUSDC(), 0, "fixture: the venue holds a position");
        _assertEqualToTheCalls("with a funded Prime venue");
    }

    bytes32 internal constant RETIRED_ADAPTER_SLOT = bytes32(uint256(7));

    /// @dev The preview reads the registry, never the retired singleton slot
    function test_previews_neverReadTheRetiredAdapterSlot() public {
        metaVifi.deployIdle(address(first), DEPLOYED);
        vm.mockCallRevert(address(metaVifi), abi.encodeCall(ICoreState.extsload, (RETIRED_ADAPTER_SLOT)), "retired");
        _assertEqualToTheCalls("without the retired slot");
    }

    /// @dev A gain the call's own mark books is counted once, over the venue's watermark
    function test_previews_equalTheCallsWithAPendingGain() public {
        metaVifi.deployIdle(address(first), DEPLOYED);
        _gain(first, GAIN);
        _wait();
        _assertEqualToTheCalls("with a pending gain");
    }

    /// @dev A gain beyond what one mark may book is counted whole by the preview and booked at the venue's rate by the
    /// call, so the preview quotes fewer shares and a higher cost than the call delivers, never the reverse
    function test_previews_stayOnTheSafeSideWithAGainBeyondTheRate() public {
        metaVifi.deployIdle(address(first), DEPLOYED);
        _gain(first, 4 * _weekAllowance(DEPLOYED));
        _wait();
        (uint256 quotedShares, uint256 quotedAssets) = _quotes();
        (uint256 minted, uint256 paid) = _calls();
        assertLt(quotedShares, minted, "previewDeposit is below deposit: the call books only part of the gain");
        assertGt(quotedAssets, paid, "previewMint is above mint for the same reason");
    }

    /// @dev The vault draws the idle USDC, the first venue's whole principal and `over` of its gain. The second
    /// venue holds the rest of the idle float, so the draw reaches the first venue, and the pull past its
    /// watermark pays that part of the gain out of the venue, where it waits for the next mark
    function _payOutOfTheFirstVenue(uint256 deployed, uint256 gain, uint256 over) internal {
        metaVifi.deployIdle(address(first), deployed);
        metaVifi.deployIdle(address(second), VENUE_CAP);
        _gain(first, gain);
        _wait();
        uint256 amount = IERC20(Addresses.USDC).balanceOf(address(metaVifi)) + deployed + over;
        vm.prank(address(vault));
        metaVifi.drawFloat(amount);
    }

    /// @dev A gain paid out of a venue is in no venue's value and waits in the core for the next mark. The
    /// preview adds it, and the call's mark books it together with what the venue still shows, at the venue's rate
    /// over the base the pull left. The preview counts the shown part whole, so it stays on the safe side
    function test_previews_stayOnTheSafeSideWithAGainPaidOutOfAVenue() public {
        _payOutOfTheFirstVenue(DEPLOYED, GAIN, GAIN / 2);
        assertEq(
            first.valuationInUSDC() - metaVifi.aycMarked(address(first)), GAIN / 2, "fixture: half the gain is shown"
        );
        assertEq(metaVifi.pendingGain(), GAIN / 2, "fixture: half the gain left with the pull");
        _assertOnTheSafeSide("with a gain paid out of a venue");
    }

    /// @dev Each venue is read against its own watermark, so a gain in one counts in full
    function test_previews_equalTheCallsWithAGainInOneOfTwoVenues() public {
        metaVifi.deployIdle(address(first), DEPLOYED);
        metaVifi.deployIdle(address(second), DEPLOYED / 2);
        _gain(second, GAIN);
        _wait();
        _assertEqualToTheCalls("with a gain in one of two venues");
    }

    /// @dev The loss in one venue does not hide the gain in the other: the preview stays under the call
    function test_previews_stayOnTheSafeSideWithAGainAndALoss() public {
        metaVifi.deployIdle(address(first), DEPLOYED);
        metaVifi.deployIdle(address(second), DEPLOYED);
        _gain(first, GAIN);
        second.lose(LOSS);
        _assertOnTheSafeSide("with a gain in one venue and a loss in the other");
    }

    function test_previews_stayOnTheSafeSideWithFeesOn() public {
        metaVifi.deployIdle(address(first), DEPLOYED);
        _gain(first, GAIN);
        vault.setFees(25, 25, 100, 2_000);
        vm.warp(block.timestamp + 30 days);
        _assertOnTheSafeSide("with fees on");
    }

    /// @dev An unreadable venue adds nothing, and the mark defers the other venue's gain while it is silent
    function test_previews_stayOnTheSafeSideWithAnUnreadableVenue() public {
        metaVifi.delistAdapter(address(second));
        FaultyAYCAdapter silent = _listFaulty(FREEZE_FLOOR);
        metaVifi.deployIdle(address(first), DEPLOYED);
        metaVifi.deployIdle(address(silent), DEPLOYED / 2);
        _gain(first, GAIN / 2);
        silent.setUnreadable(true);
        // A silent venue closes the price doors until its freeze window has run from the first mark that saw it
        keeper.markYield();
        vm.warp(block.timestamp + FREEZE_FLOOR);
        _assertOnTheSafeSide("with an unreadable venue");
    }

    /// @dev A closed venue books losses and no gain, so the mark books less than the venue shows
    function test_previews_stayOnTheSafeSideWithAClosedVenueThatGained() public {
        metaVifi.deployIdle(address(first), DEPLOYED);
        _gain(first, GAIN);
        metaVifi.stepAdapterCap(address(first), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        _assertOnTheSafeSide("with a closed venue");
    }

    /// @dev Over any deployed amount and any gain a venue may show, the previews equal the calls
    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_previews_equalTheCallsOverTheDeployedAmountAndGain(uint256 deployed, uint256 gain) public {
        deployed = bound(deployed, 1e6, VENUE_CAP);
        gain = bound(gain, 0, _weekAllowance(deployed)); // inside what one mark books after a week
        metaVifi.deployIdle(address(first), deployed);
        _gain(first, gain);
        _wait();
        _assertEqualToTheCalls("over the fuzzed amounts");
    }

    /// @dev Over any deployed amount, any gain and any part of it paid out, the previews stay on the safe side of the
    /// calls: they never promise more, because the call's mark books the part the venue still shows at the venue's
    /// rate
    /// forge-config: default.fuzz.runs = 256
    /// forge-config: pr.fuzz.runs = 256
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_previews_stayOnTheSafeSideOverAGainPaidOutOfAVenue(
        uint256 deployed,
        uint256 gain,
        uint256 paidOut
    ) public {
        deployed = bound(deployed, 1e6, VENUE_CAP);
        gain = bound(gain, 0, _weekAllowance(deployed)); // inside what one mark books after a week
        paidOut = bound(paidOut, 0, gain);
        _payOutOfTheFirstVenue(deployed, gain, paidOut);
        assertEq(metaVifi.pendingGain(), paidOut, "fixture: the pull left that part of the gain pending");
        (uint256 quotedShares, uint256 quotedAssets) = _quotes();
        (uint256 minted, uint256 paid) = _calls();
        assertLe(quotedShares, minted, "previewDeposit <= deposit over the fuzzed amounts with a gain paid out");
        assertGe(quotedAssets, paid, "previewMint >= mint over the fuzzed amounts with a gain paid out");
    }
}
