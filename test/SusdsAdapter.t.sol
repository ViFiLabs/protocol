// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";
import {AdapterRegistryMock} from "test/utils/AdapterRegistryMock.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @notice The one thing PSM3 prices sUSDS with. Declared inline rather than imported: the
/// tests below mock it, so they need the selector and nothing else.
interface IRateProvider {
    function getConversionRate() external view returns (uint256);
}

/// @notice The AYC yield venue in isolation. `metaVifi` here is a bare `makeAddr` actor, not
/// `MetaVifi` -- the venue is gated to whatever address deployed it as `metaVifi`, and knows
/// nothing else about the protocol, so a stand-in actor exercises the whole contract.
contract SusdsAdapterTest is ForkFixture {
    /// @dev The venue's plausibility ceiling: a gain may not exceed 20% over the cost
    /// basis. Far above anything sUSDS earns on these horizons -- 30 days is ~0.5% --
    /// so it never binds on honest yield, while a venue claiming a multiple of what
    /// went in is clamped to the basis plus this.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    // How far above par sUSDS may be priced before `_deploy` refuses. Mirrors
    // `config.toml`'s `[ayc].susds_max_premium_bps`, which is the deployed policy;
    // `test_config_carriesAPremiumBoundTheLiveRateClears` is what keeps the two in step.
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;

    IERC20 internal constant USDC = IERC20(Addresses.USDC);
    IERC20 internal constant SUSDS = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    SusdsAdapter internal adapter;
    address internal metaVifi = makeAddr("metaVifi");

    function setUp() public override {
        super.setUp();
        metaVifi = address(new AdapterRegistryMock(MAX_GAIN_BPS));
        adapter = new SusdsAdapter(metaVifi, Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
    }

    function _deposit(uint256 usdcIn) internal {
        fundUSDC(metaVifi, usdcIn);
        vm.startPrank(metaVifi);
        USDC.approve(address(adapter), usdcIn);
        adapter.deposit(usdcIn);
        vm.stopPrank();
    }

    /// @dev A round trip must not lose more than the venue's own rounding. Measured on the
    /// pinned fork: depositing 1_000e6 USDC and withdrawing the resulting
    /// `valuationInUSDC()` back returns 999999998 -- 2 raw units of dust, not 1. Two
    /// independent floor-roundings compound: `deposit`'s `swapExactIn` (USDC -> sUSDS)
    /// rounds down once, and `valuationInUSDC`'s `previewSwapExactIn` (sUSDS -> USDC)
    /// rounds down again on the way back, each losing up to just under one raw USDC unit
    /// of fixed-point precision. The residue is asserted at its measured value, not a
    /// tolerance fitted around it.
    function test_roundTrip_returnsWhatWentIn() public {
        uint256 usdcIn = 1_000e6;
        _deposit(usdcIn);

        uint256 recoverable = adapter.valuationInUSDC();
        vm.prank(metaVifi);
        adapter.withdrawExact(recoverable, metaVifi);

        assertEq(USDC.balanceOf(metaVifi), recoverable, "the core received exactly what it asked to withdraw");
        assertEq(
            usdcIn - recoverable,
            2,
            "the measured round-trip residue: 2 raw USDC units from two compounded floor-roundings"
        );
    }

    /// @dev `valuationInUSDC` is REALIZABLE, not notional: it previews the whole position
    /// back through the venue that would actually pay it. A notional mark would price
    /// tokens the protocol could not convert.
    function test_valuation_isTheRealizablePreview() public {
        _deposit(1_000e6);

        uint256 susdsBal = SUSDS.balanceOf(address(adapter));
        uint256 expected = PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, susdsBal);
        assertEq(adapter.valuationInUSDC(), expected, "valuation previews the whole sUSDS balance through PSM3");
    }

    /// @dev It must round DOWN. This mark feeds the vault's NAV, so an over-report is a
    /// share price that pays departing holders with money that is not there. Checked
    /// against PSM3's own inverse preview rather than by re-running the round trip (that is
    /// `test_roundTrip_returnsWhatWentIn`'s job, and it only proves payability as a
    /// byproduct of not reverting): the sUSDS a `swapExactOut` would need to deliver
    /// exactly the reported valuation must not exceed the balance the adapter actually
    /// holds. A mark that rounded up would ask for more sUSDS than exists to pay it.
    function test_valuation_roundsDownAgainstItself() public {
        _deposit(1_000e6);

        uint256 valuation = adapter.valuationInUSDC();
        uint256 requiredIn = PSM.previewSwapExactOut(Addresses.SUSDS, Addresses.USDC, valuation);

        assertLe(
            requiredIn, SUSDS.balanceOf(address(adapter)), "the reported valuation is truly payable, not rounded up"
        );
    }

    function test_deposit_revertsForAnyoneButTheCore() public {
        fundUSDC(address(this), 1_000e6);
        USDC.approve(address(adapter), 1_000e6);

        vm.expectRevert(Errors.AYCAdapter__NotMetaVifi.selector);
        adapter.deposit(1_000e6);
    }

    function test_withdrawExact_revertsForAnyoneButTheCore() public {
        _deposit(1_000e6);

        vm.expectRevert(Errors.AYCAdapter__NotMetaVifi.selector);
        adapter.withdrawExact(1, address(this));
    }

    /// @dev The constructor's own guard, exercised because `ZeroMetaVifi` is declared on the
    /// produced interface and a zero `metaVifi` would leave the venue permanently ungated
    /// (`onlyMetaVifi` would then admit only address(0), which is unreachable as a `msg.sender`
    /// but also unfixable -- there is no setter).
    function test_constructor_revertsForZeroMetaVifi() public {
        vm.expectRevert(Errors.AYCAdapter__ZeroMetaVifi.selector);
        new SusdsAdapter(address(0), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
    }

    /// @dev The live PSM3 binds USDC and sUSDS; the same two tokens in each other's place are refused, so an
    /// adapter cannot be built that would approve the PSM3 for tokens it does not trade.
    function test_constructor_refusesTheLivePsmForSwappedTokenArguments() public {
        vm.expectRevert(
            abi.encodeWithSelector(Errors.SusdsAdapter__PsmUsdcMismatch.selector, Addresses.SUSDS, Addresses.USDC)
        );
        new SusdsAdapter(metaVifi, Addresses.SUSDS, Addresses.USDC, Addresses.PSM3, MAX_PREMIUM_BPS);
    }

    /// @dev The deployment check reads these two and compares them with the pinned constants
    function test_getters_returnThePinnedAddresses() public view {
        assertEq(adapter.susds(), Addresses.SUSDS, "sUSDS");
        assertEq(adapter.psm(), Addresses.PSM3, "PSM3");
    }

    /// @dev THE VALUATION IS BALANCE-FED, AND THIS IS WHAT BOUNDS IT. Every ledger in
    /// `MetaVifi` is a written number precisely so a donation cannot inflate what the vault
    /// reports; this contract is the one place that discipline cannot hold, because the only
    /// honest way to price a position is to ask the venue what it would pay for the balance
    /// it actually holds. So anyone may send sUSDS here and inflate `gross` -- and since
    /// this number is the AYC term of the backing bound, an unbounded mark would inflate the
    /// vault's share price with it. The ceiling caps the damage at the cost basis plus
    /// `maxGainBps`, whatever the balance says.
    function test_valuation_isClampedByThePlausibilityCeiling() public {
        _deposit(10_000e6);
        uint256 honest = adapter.valuationInUSDC();
        uint256 ceiling = adapter.principal() + (adapter.principal() * MAX_GAIN_BPS) / 10_000;
        assertLt(honest, ceiling, "honest yield sits well under the ceiling, so it is not binding here");

        // A donation an attacker can make at any time, with no permission and no cost to us.
        deal(Addresses.SUSDS, address(adapter), SUSDS.balanceOf(address(adapter)) * 100);

        assertEq(adapter.valuationInUSDC(), ceiling, "the mark is clamped to the basis plus the bound");
        assertLt(adapter.valuationInUSDC(), honest * 50, "and nowhere near what the donated balance claims");
    }

    /// @dev Basis follows the remaining position. The venue's rounding can reduce it by a unit.
    function test_principal_tracksRemainingCostBasis() public {
        assertEq(adapter.principal(), 0, "nothing deposited yet");
        _deposit(10_000e6);
        assertEq(adapter.principal(), 10_000e6, "up by the deposit");

        vm.prank(metaVifi);
        adapter.withdrawExact(4_000e6, metaVifi);
        assertApproxEqAbs(adapter.principal(), 6_000e6, 1, "remaining basis follows the fraction withdrawn");
    }

    /// @dev Unoptimized, 1,000 runs took 1.42 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_withdrawExact_preservesUnmarkedYield(uint256 fractionSeed, uint256 yieldSeed) public {
        uint256 deposit = 100_000e6;
        _deposit(deposit);
        uint256 donation = deposit * bound(yieldSeed, 1, MAX_GAIN_BPS) / 10_000;
        fundUSDC(address(this), donation);
        USDC.approve(Addresses.PSM3, donation);
        PSM.swapExactIn(Addresses.USDC, Addresses.SUSDS, donation, 0, address(adapter), 0);
        uint256 payout = deposit * bound(fractionSeed, 0, 10_000) / 10_000;

        // PSM3 refuses zero output. The 0% case leaves the position unchanged.
        if (payout != 0) {
            vm.prank(metaVifi);
            adapter.withdrawExact(payout, metaVifi);
        }

        uint256 gross = PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, SUSDS.balanceOf(address(adapter)));
        assertEq(USDC.balanceOf(metaVifi), payout);
        assertApproxEqAbs(adapter.valuationInUSDC(), gross, 4);
        assertLe(payout + adapter.valuationInUSDC(), deposit + deposit * MAX_GAIN_BPS / 10_000);
    }

    function test_deposit_gas() public {
        fundUSDC(metaVifi, 100_000e6);
        vm.startPrank(metaVifi);
        USDC.approve(address(adapter), 100_000e6);
        adapter.deposit(100_000e6);
        vm.snapshotGasLastCall("SusdsAdapter deposit");
        vm.stopPrank();
    }

    function test_withdrawExact_gas() public {
        _deposit(100_000e6);
        vm.prank(metaVifi);
        adapter.withdrawExact(99_000e6, metaVifi);
        vm.snapshotGasLastCall("SusdsAdapter withdrawExact");
    }

    function test_bytecodeSize_isDeployable() public {
        uint256 size = address(adapter).code.length;
        assertLe(size, 24_576);
        vm.snapshotValue("SusdsAdapter bytecode size", size);
    }

    /*  the par-anchored swap bounds  */

    /// @dev THE DEPLOY FLOOR BINDS ON THE LIVE RATE, WITH NO MOCK AT ALL, which is what
    /// separates it from the bound it replaced. The old `_deploy` passed
    /// `PSM.previewSwapExactIn(...)` as `minAmountOut`, and `previewSwapExactIn` and
    /// `swapExactIn` both resolve through `PSM3._getSwapQuote` against the same
    /// `getConversionRate()` read -- so no rate, real or mocked, could ever make
    /// `require(amountOut >= minAmountOut)` fire. The floor is par discounted by
    /// `maxPremiumBps` instead, so an adapter built with a premium bound under the live
    /// premium refuses its own first deposit.
    /// @dev 1_000 BPS IS ONE BOUND UNDER THE LIVE FIGURE, not an arbitrary tight number: the
    /// premium is asserted here off the rate provider itself, so the choice is anchored to
    /// measured state rather than to a literal that a rate change would quietly invalidate.
    function test_deploy_refusesAPremiumPastTheBound() public {
        uint256 rate = IRateProvider(PSM.rateProvider()).getConversionRate();
        uint256 livePremiumBps = (rate * 10_000) / 1e27 - 10_000;
        assertGt(livePremiumBps, 1_000, "not vacuous: the live premium really is past the tight bound");
        assertLt(livePremiumBps, MAX_PREMIUM_BPS, "and inside the one the fixture ships");

        SusdsAdapter tight = new SusdsAdapter(metaVifi, Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, 1_000);
        fundUSDC(metaVifi, 1_000e6);
        vm.startPrank(metaVifi);
        USDC.approve(address(tight), 1_000e6);
        vm.expectRevert(bytes("PSM3/amountOut-too-low"));
        tight.deposit(1_000e6);
        vm.stopPrank();
    }

    /// @dev THE THREAT THE FLOOR EXISTS FOR: a rate provider reporting sUSDS far above its
    /// true value makes `usdcAmount` dollars buy proportionally less of it, so the adapter
    /// hands over real money for a position that cannot buy it back. PSM3 reads the rate
    /// live and unconditionally (`PSM3._convertToSUsds`), so the venue itself offers nothing
    /// against this; the par anchor is the only reference that does not move with the rate.
    /// @dev Mocking the rate provider is the point rather than a shortcut. It is an external
    /// dependency this adapter cannot verify and which genuinely can report a wrong number,
    /// so this is the state the guard is for -- not a value PSM3's own constructor rejects.
    function test_deploy_refusesARateProviderReportingSusdsFarAbovePar() public {
        vm.mockCall(PSM.rateProvider(), abi.encodeWithSignature("getConversionRate()"), abi.encode(uint256(2e27)));

        fundUSDC(metaVifi, 1_000e6);
        vm.startPrank(metaVifi);
        USDC.approve(address(adapter), 1_000e6);
        vm.expectRevert(bytes("PSM3/amountOut-too-low"));
        adapter.deposit(1_000e6);
        vm.stopPrank();
    }

    /// @dev THE WITHDRAW CEILING IS PAR AND IT NEEDS NO TOLERANCE, because a savings vault's
    /// conversion rate is at or above `1e27` by construction: buying `usdcAmount` USDC costs
    /// `usdcAmount * 1e12 * 1e27 / rate` sUSDS wei, which is par or less at any honest rate.
    /// A rate BELOW par inverts that, and the bound it replaced -- `SUSDS.balanceOf(this)`,
    /// "spend whatever it takes" -- would have paid it out of the whole position.
    /// @dev THE POSITION IS DELIBERATELY AMPLE, so the refusal is the ceiling and not a
    /// failed transfer: 10,000 USDC in buys ~9,024e18 sUSDS, and 100 USDC out at the mocked
    /// rate costs ~111e18, far inside the balance. `require(amountIn <= maxAmountIn)` is what
    /// fires (`PSM3.sol:148`), which the revert string pins.
    function test_withdrawExact_refusesPayingMoreThanParForTheDollarsOut() public {
        _deposit(10_000e6);
        uint256 held = SUSDS.balanceOf(address(adapter));

        vm.mockCall(PSM.rateProvider(), abi.encodeWithSignature("getConversionRate()"), abi.encode(uint256(0.9e27)));
        assertGt(held, PSM.previewSwapExactOut(Addresses.SUSDS, Addresses.USDC, 100e6), "the position can pay it");
        assertGt(
            PSM.previewSwapExactOut(Addresses.SUSDS, Addresses.USDC, 100e6),
            100e6 * 1e12,
            "and the sub-par rate really does put the cost past par"
        );

        vm.prank(metaVifi);
        vm.expectRevert(bytes("PSM3/amountIn-too-high"));
        adapter.withdrawExact(100e6, metaVifi);
    }

    /// @dev The constructor's guard on the one free numeric input it takes. A premium bound
    /// this wide admits a rate of 1.5 USDS per sUSDS, which is not a bound on anything the
    /// savings rate will reach in this venue's life, so the value is a typo rather than a
    /// policy and the deploy is refused with the figure in the payload.
    function test_constructor_refusesAPremiumBoundThatIsNotABound() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.SusdsAdapter__PremiumBoundTooLoose.selector, 5_001));
        new SusdsAdapter(metaVifi, Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, 5_001);
    }

    /// @notice THE DEPLOYED POLICY IS THE CONFIG VALUE, NOT THIS FILE'S LITERAL, so the two
    /// are asserted equal and the config one is asserted to actually clear the live rate. A
    /// key renamed or mistyped parses to zero and `Deploy.resolveSusdsMaxPremiumBps` refuses
    /// it here rather than at a deploy; a value under the live premium would refuse every
    /// `deployIdle` after a green deployment, which is the failure this catches early.
    /// @dev It reads the COMMITTED `config.toml` rather than a fixture string, which is the
    /// point: the number an operator ships is the number under test. The margin is only
    /// asserted to be positive, not to be any particular size -- the size is a risk appetite
    /// and the file says so, while "it must clear the live rate at all" is arithmetic.
    function test_config_carriesAPremiumBoundTheLiveRateClears() public view {
        uint256 configured = Deploy.resolveSusdsMaxPremiumBps(vm.readFile("config.toml"));
        assertEq(configured, MAX_PREMIUM_BPS, "the fixture tracks the deployed policy");

        uint256 rate = IRateProvider(PSM.rateProvider()).getConversionRate();
        uint256 livePremiumBps = (rate * 10_000) / 1e27 - 10_000;
        assertGt(configured, livePremiumBps, "and the bound clears the live premium, so a deploy can land");
    }

    /// @dev Every AYC venue must settle a withdrawal in the same transaction.
    /// Making it queryable is what lets a queued-redemption venue be refused at admission
    /// rather than at the first swap that cannot settle.
    function test_isSynchronous_saysSo() public view {
        assertTrue(adapter.isSynchronous(), "PSM3 swaps atomically");
    }

    function test_priceUpdatedAt_isAValidPastTimestampAtTheForkBlock() public view {
        uint256 updatedAt = adapter.priceUpdatedAt();
        assertGt(updatedAt, 0);
        assertLe(updatedAt, block.timestamp);
    }

    /*  sweeping what a full pull left behind  */

    /// @dev The inverted Cyfrin #12 case on the real PSM3: sUSDS sent to the adapter lifts its value past the
    /// ceiling, a full pull of the counted value clears the basis, and the sweep pays out what stayed behind.
    function test_sweep_paysTheValueAboveTheCeilingAfterAFullPull() public {
        _deposit(50_000e6);
        uint256 donation = 15_000e6;
        fundUSDC(address(this), donation);
        USDC.approve(Addresses.PSM3, donation);
        PSM.swapExactIn(Addresses.USDC, Addresses.SUSDS, donation, 0, address(adapter), 0);
        uint256 ceiling = adapter.principal() + adapter.principal() * MAX_GAIN_BPS / 10_000;
        assertEq(adapter.valuationInUSDC(), ceiling, "the venue reads at its ceiling");

        vm.prank(metaVifi);
        adapter.withdrawExact(ceiling, metaVifi);
        assertEq(adapter.principal(), 0, "a full pull at the ceiling clears the basis");
        assertGt(SUSDS.balanceOf(address(adapter)), 0, "and sUSDS worth more than the donation's share stays");
        assertEq(adapter.valuationInUSDC(), 0, "where the valuation cannot see it");
        uint256 left = PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, SUSDS.balanceOf(address(adapter)));
        assertGt(left, 4_000e6, "the stranded value is the excess over the ceiling");

        uint256 coreBefore = USDC.balanceOf(metaVifi);
        vm.prank(metaVifi);
        uint256 paid = adapter.sweep(metaVifi);

        assertEq(paid, left, "the sweep pays what the preview quoted");
        assertEq(USDC.balanceOf(metaVifi) - coreBefore, paid);
        assertEq(SUSDS.balanceOf(address(adapter)), 0, "no sUSDS is left");
        assertEq(adapter.principal(), 0, "the basis stays zero");
        assertEq(adapter.valuationInUSDC(), 0);
    }

    function test_sweep_sweepsATransferMadeAfterTheAdapterWasEmptied() public {
        _deposit(10_000e6);
        uint256 all = adapter.valuationInUSDC();
        vm.prank(metaVifi);
        adapter.withdrawExact(all, metaVifi);
        assertEq(adapter.principal(), 0);

        uint256 donation = 1_000e6;
        fundUSDC(address(this), donation);
        USDC.approve(Addresses.PSM3, donation);
        PSM.swapExactIn(Addresses.USDC, Addresses.SUSDS, donation, 0, address(adapter), 0);
        uint256 quote = PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, SUSDS.balanceOf(address(adapter)));

        vm.prank(metaVifi);
        uint256 paid = adapter.sweep(address(this));
        assertEq(paid, quote);
        assertEq(USDC.balanceOf(address(this)), quote);
        assertEq(SUSDS.balanceOf(address(adapter)), 0);
    }

    function test_sweep_paysZeroForAnEmptyAdapter() public {
        vm.prank(metaVifi);
        assertEq(adapter.sweep(address(this)), 0);
    }

    /// @dev A balance too small to buy one raw USDC unit is left where it is; PSM3 refuses a zero-out swap
    /// only on a zero input, so the adapter skips the swap itself
    function test_sweep_leavesABalanceWorthLessThanOneRawUnit() public {
        deal(Addresses.SUSDS, address(adapter), 1e11);
        assertEq(PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, 1e11), 0, "worth less than a raw unit");

        vm.prank(metaVifi);
        assertEq(adapter.sweep(address(this)), 0);
        assertEq(SUSDS.balanceOf(address(adapter)), 1e11);
    }

    function test_sweep_revertsForAnyoneButTheCore() public {
        vm.expectRevert(Errors.AYCAdapter__NotMetaVifi.selector);
        adapter.sweep(address(this));
    }

    function test_sweep_revertsWhileTheBasisIsOpen() public {
        _deposit(1_000e6);
        vm.prank(metaVifi);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYCAdapter__SweepWithBasis.selector, 1_000e6));
        adapter.sweep(metaVifi);
    }

    /// @dev The sweep keeps the par bound of a withdrawal: a rate provider that prices sUSDS below par makes it
    /// revert instead of selling the position cheap, and a reverting sweep reverts the delisting
    function test_sweep_refusesARateBelowPar() public {
        deal(Addresses.SUSDS, address(adapter), 1_000e18);
        vm.mockCall(PSM.rateProvider(), abi.encodeWithSignature("getConversionRate()"), abi.encode(uint256(0.9e27)));

        vm.prank(metaVifi);
        vm.expectRevert(bytes("PSM3/amountOut-too-low"));
        adapter.sweep(address(this));
    }
}
