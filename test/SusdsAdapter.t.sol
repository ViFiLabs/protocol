// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {SusdsAdapter} from "src/SusdsAdapter.sol";
import {Addresses} from "src/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";

/// @notice The AYC yield venue in isolation. `core` here is a bare `makeAddr` actor, not
/// `MetaVifi` -- the venue is gated to whatever address deployed it as `core`, and knows
/// nothing else about the protocol, so a stand-in actor exercises the whole contract.
contract SusdsAdapterTest is ForkFixture {
    IERC20 internal constant USDC = IERC20(Addresses.USDC);
    IERC20 internal constant SUSDS = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    SusdsAdapter internal adapter;
    address internal core = makeAddr("core");

    function setUp() public override {
        super.setUp();
        adapter = new SusdsAdapter(core);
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

        vm.expectRevert(SusdsAdapter.NotCore.selector);
        adapter.deposit(1_000e6);
    }

    function test_withdrawExact_revertsForAnyoneButTheCore() public {
        _deposit(1_000e6);

        vm.expectRevert(SusdsAdapter.NotCore.selector);
        adapter.withdrawExact(1, address(this));
    }

    /// @dev The constructor's own guard, exercised because `ZeroCore` is declared on the
    /// produced interface and a zero `core` would leave the venue permanently ungated
    /// (`onlyCore` would then admit only address(0), which is unreachable as a `msg.sender`
    /// but also unfixable -- there is no setter).
    function test_constructor_revertsForZeroCore() public {
        vm.expectRevert(SusdsAdapter.ZeroCore.selector);
        new SusdsAdapter(address(0));
    }
}
