// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Dollars} from "src/utils/Money.sol";
import {Errors} from "src/utils/Errors.sol";
import {GasHeavyAdapter, HonestAdapter, RevertingAdapter} from "test/utils/AYCMocks.sol";

/// @notice The join between the core and its adapters: admission, enumeration,
/// and the custody sum I7 will read.
/// @dev The sum's per-adapter containment is measured in `AYCRead.t.sol`; this
/// is about the set it ranges over and what capping and haircutting do to it.
contract AYCRegistryTest is Test {
    address internal constant GOV = address(0x60F);
    address internal constant NOT_GOV = address(0xBAD);

    ViFiCore internal core;

    function setUp() public {
        core = new ViFiCore(GOV, address(0x05DC));
    }

    function _params(uint256 cap, uint256 haircutBps) internal pure returns (DataTypes.AdmissionParams memory) {
        return DataTypes.AdmissionParams({
            exposureCap: cap,
            haircut: haircutBps,
            trustBand: 1e18,
            staleness: 1 days,
            harvestCadence: 1 days,
            validAt: 0
        });
    }

    function _list(address adapter, uint256 cap, uint256 haircutBps) internal {
        vm.prank(GOV);
        core.listAdapter(adapter, _params(cap, haircutBps));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        admission                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_listAdapter_admitsAndEnumerates() public {
        address a = address(new HonestAdapter(1_000e6));
        _list(a, 10_000e6, 0);

        (uint256 total, uint256 unreadable) = core.aycCustodyValuation();
        assertEq(total, 1_000e6, "the admitted adapter was not summed");
        assertEq(unreadable, 0);
    }

    /// @dev The registry is append-only, so a second listing would double-count
    /// the same adapter in the sum I7 asserts against.
    function test_listAdapter_rejectsReadmission() public {
        address a = address(new HonestAdapter(1_000e6));
        _list(a, 10_000e6, 0);

        vm.prank(GOV);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__AlreadyAdmitted.selector, a));
        core.listAdapter(a, _params(10_000e6, 0));
    }

    /// @dev A zero cap is what marks an adapter absent, so admitting at zero
    /// would append one the set can never see - a silent no-op, not an error.
    function test_listAdapter_rejectsZeroExposureCap() public {
        // Deployed before arming: `expectRevert` binds the next call, and a
        // `new` in the argument list would take it instead of the listing.
        address a = address(new HonestAdapter(1e6));

        vm.prank(GOV);
        vm.expectRevert(Errors.AYC__ZeroExposureCap.selector);
        core.listAdapter(a, _params(0, 0));
    }

    /// @dev A zero band would freeze the mark's gain allowance for the
    /// position's whole life, with no setter to repair it - unrepresentable
    /// at the constructor, like the zero cap above. The band's compiled
    /// range is #48's ruling; this is only the floor.
    function test_listAdapter_rejectsZeroTrustBand() public {
        address a = address(new HonestAdapter(1e6));
        DataTypes.AdmissionParams memory p = _params(10_000e6, 0);
        p.trustBand = 0;

        vm.prank(GOV);
        vm.expectRevert(Errors.AYC__ZeroTrustBand.selector);
        core.listAdapter(a, p);
    }

    /// @dev A haircut above 100% would underflow inside the loop every mark
    /// runs over every adapter - one bad listing bricks marking for all of
    /// them, permanently, with no delist. 100% itself is legal: a full
    /// discount is a zero contribution, not a panic.
    function test_listAdapter_rejectsHaircutAboveTotal() public {
        address a = address(new HonestAdapter(1e6));

        vm.prank(GOV);
        vm.expectRevert(Errors.AYC__HaircutExceedsTotal.selector);
        core.listAdapter(a, _params(10_000e6, 10_001));

        vm.prank(GOV);
        core.listAdapter(a, _params(10_000e6, 10_000)); // the boundary lists
    }

    function test_listAdapter_rejectsZeroAdapter() public {
        vm.prank(GOV);
        vm.expectRevert(Errors.AYC__ZeroAddress.selector);
        core.listAdapter(address(0), _params(10_000e6, 0));
    }

    /// @dev The gate is provisional (see `onlyGovernance`), but it is a gate.
    function test_listAdapter_revertsForNonGovernance() public {
        address a = address(new HonestAdapter(1e6));

        vm.prank(NOT_GOV);
        vm.expectRevert(Errors.VFC__NotGovernance.selector);
        core.listAdapter(a, _params(10_000e6, 0));
    }

    function test_listAdapter_emitsTheAdmission() public {
        address a = address(new HonestAdapter(1e6));
        DataTypes.AdmissionParams memory p = _params(10_000e6, 250);

        vm.expectEmit(true, false, false, true);
        emit IViFiCore.AdapterListed(a, p);
        vm.prank(GOV);
        core.listAdapter(a, p);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     the custody sum                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_custodyValuation_emptyRegistryIsZero() public view {
        (uint256 total, uint256 unreadable) = core.aycCustodyValuation();
        assertEq(total, 0);
        assertEq(unreadable, 0);
    }

    /// @dev The haircut discounts what an honest adapter reports, at its own
    /// admitted rate, so one asset's generosity cannot subsidize another's.
    function test_custodyValuation_appliesEachAdaptersOwnHaircut() public {
        _list(address(new HonestAdapter(1_000e6)), 10_000e6, 1_000); // 10%
        _list(address(new HonestAdapter(1_000e6)), 10_000e6, 0);

        (uint256 total,) = core.aycCustodyValuation();
        assertEq(total, 900e6 + 1_000e6, "the haircuts were not applied per adapter");
    }

    /// @dev The cap does NOT clamp the valuation, and the inverted assertion is
    /// the point. It bounds principal at deployment; an AYC's value grows
    /// monotonically from there, so a healthy position passes any fixed cap
    /// with certainty and clamping would confiscate the yield it exists to
    /// earn. A position reporting above its cap is the normal mature state,
    /// not evidence of anything, and it is counted in full.
    function test_custodyValuation_doesNotClampAPositionAboveItsCap() public {
        _list(address(new HonestAdapter(1_000_000e6)), 500e6, 0);

        (uint256 total,) = core.aycCustodyValuation();
        assertEq(total, 1_000_000e6, "an accrued position was clamped to its principal bound");
    }

    /// @dev And the haircut still applies to the whole of it, since the haircut
    /// discounts the report rather than bounding the size.
    function test_custodyValuation_haircutsTheWholeAccruedPosition() public {
        _list(address(new HonestAdapter(1_000_000e6)), 500e6, 1_000); // 10%

        (uint256 total,) = core.aycCustodyValuation();
        assertEq(total, 900_000e6, "the haircut did not reach the accrued value");
    }

    /// @dev The containment made visible at the set level: a broken adapter
    /// costs its own contribution, not the whole sum.
    function test_custodyValuation_isolatesABrokenAdapter() public {
        _list(address(new HonestAdapter(1_000e6)), 10_000e6, 0);
        _list(address(new RevertingAdapter()), 10_000e6, 0);
        _list(address(new GasHeavyAdapter()), 10_000e6, 0);

        (uint256 total, uint256 unreadable) = core.aycCustodyValuation();
        assertEq(total, 1_000e6, "the healthy adapter was lost with the broken ones");
        assertEq(unreadable, 2, "the silent adapters were not reported");
    }

    /// @dev The number a caller must not ignore: a sum that looks complete
    /// while two adapters said nothing understates custody by their value.
    function test_custodyValuation_reportsSilenceRatherThanHidingIt() public {
        _list(address(new RevertingAdapter()), 10_000e6, 0);

        (uint256 total, uint256 unreadable) = core.aycCustodyValuation();
        assertEq(total, 0, "a silent adapter contributed value");
        assertGt(unreadable, 0, "silence was hidden behind a clean zero");
    }

    function test_custodyValuation_gas() public {
        _list(address(new HonestAdapter(1_000e6)), 10_000e6, 250);
        _list(address(new HonestAdapter(2_000e6)), 10_000e6, 250);
        core.aycCustodyValuation();
        vm.snapshotGasLastCall("aycCustodyValuation (two adapters)");
    }
}
