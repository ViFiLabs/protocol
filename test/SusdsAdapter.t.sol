// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {SusdsAdapter} from "src/SusdsAdapter.sol";
import {BaseAYCAdapter} from "src/BaseAYCAdapter.sol";
import {Addresses} from "src/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";

/// @notice The AYC yield venue in isolation. `core` here is a bare `makeAddr` actor, not
/// `MetaVifi` -- the venue is gated to whatever address deployed it as `core`, and knows
/// nothing else about the protocol, so a stand-in actor exercises the whole contract.
contract SusdsAdapterTest is ForkFixture {
    /// @dev The venue's plausibility ceiling: a gain may not exceed 20% over the cost
    /// basis. Far above anything sUSDS earns on these horizons -- 30 days is ~0.5% --
    /// so it never binds on honest yield, while a venue claiming a multiple of what
    /// went in is clamped to the basis plus this.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    IERC20 internal constant USDC = IERC20(Addresses.USDC);
    IERC20 internal constant SUSDS = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    SusdsAdapter internal adapter;
    address internal core = makeAddr("core");

    function setUp() public override {
        super.setUp();
        adapter = new SusdsAdapter(core, MAX_GAIN_BPS);
    }

    function _deposit(uint256 usdcIn) internal {
        fundUSDC(core, usdcIn);
        vm.startPrank(core);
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
        vm.prank(core);
        adapter.withdrawExact(recoverable, core);

        assertEq(USDC.balanceOf(core), recoverable, "the core received exactly what it asked to withdraw");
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

        vm.expectRevert(BaseAYCAdapter.NotCore.selector);
        adapter.deposit(1_000e6);
    }

    function test_withdrawExact_revertsForAnyoneButTheCore() public {
        _deposit(1_000e6);

        vm.expectRevert(BaseAYCAdapter.NotCore.selector);
        adapter.withdrawExact(1, address(this));
    }

    /// @dev The constructor's own guard, exercised because `ZeroCore` is declared on the
    /// produced interface and a zero `core` would leave the venue permanently ungated
    /// (`onlyCore` would then admit only address(0), which is unreachable as a `msg.sender`
    /// but also unfixable -- there is no setter).
    function test_constructor_revertsForZeroCore() public {
        vm.expectRevert(BaseAYCAdapter.ZeroCore.selector);
        new SusdsAdapter(address(0), MAX_GAIN_BPS);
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

    /// @dev The cost basis is what the ceiling is a ceiling OVER, so it has to follow the
    /// money in both directions rather than only up.
    function test_principal_tracksWhatTheCorePutInAndTookOut() public {
        assertEq(adapter.principal(), 0, "nothing deposited yet");
        _deposit(10_000e6);
        assertEq(adapter.principal(), 10_000e6, "up by the deposit");

        vm.prank(core);
        adapter.withdrawExact(4_000e6, core);
        assertEq(adapter.principal(), 6_000e6, "and down by the withdrawal");
    }

    /// @dev D24 requires every AYC venue to settle a withdrawal in the same transaction.
    /// Making it queryable is what lets a queued-redemption venue be refused at admission
    /// rather than at the first swap that cannot settle.
    function test_isSynchronous_saysSo() public view {
        assertTrue(adapter.isSynchronous(), "PSM3 swaps atomically");
    }
}
