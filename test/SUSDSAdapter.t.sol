// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {SUSDSAdapter} from "src/SUSDSAdapter.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Errors} from "src/utils/Errors.sol";
import {MockSavingsVault} from "test/utils/AYCMocks.sol";

/// @notice The first admitted yield asset's valuation.
/// @dev The containment around the read is measured in `libraries/AYCRead.t.sol`;
/// this is about the number itself and the two conversions that produce it.
contract SUSDSAdapterTest is Test {
    address internal constant CORE = address(0xC0FFEE);

    MockSavingsVault internal vault;
    SUSDSAdapter internal adapter;

    function setUp() public {
        vault = new MockSavingsVault();
        adapter = new SUSDSAdapter(IERC4626(address(vault)), CORE);
    }

    /// @dev At par the position is its share count, scaled 18d to USDC's 6d.
    function test_valuationInUSDC_atParIsTheScaledBalance() public {
        vault.setBalance(CORE, 1_000e18);
        vault.setRate(1e18);

        assertEq(adapter.valuationInUSDC(), 1_000e6, "par valued wrong");
    }

    /// @dev The whole point of a rate-accruing asset: the same shares are worth
    /// more as the vault's price per share rises.
    function test_valuationInUSDC_followsThePricePerShare() public {
        vault.setBalance(CORE, 1_000e18);
        vault.setRate(1.05e18);

        assertEq(adapter.valuationInUSDC(), 1_050e6, "the accrual was not picked up");
    }

    /// @dev It values the core's position, never its own. Under core-custody an
    /// adapter reading its own balance would report nothing, which is the bug
    /// this pins rather than a hypothetical.
    function test_valuationInUSDC_valuesTheCoreNotItself() public {
        vault.setBalance(address(adapter), 5_000e18);
        vault.setBalance(CORE, 1_000e18);
        vault.setRate(1e18);

        assertEq(adapter.valuationInUSDC(), 1_000e6, "it valued its own balance");
    }

    function test_valuationInUSDC_emptyPositionIsZero() public {
        vault.setRate(1e18);

        assertEq(adapter.valuationInUSDC(), 0);
    }

    /// @dev The 18d to 6d crossing floors, so the residue stays on the
    /// protocol's side: an adapter never over-reports through rounding.
    function test_valuationInUSDC_roundsDownAgainstItself() public {
        vault.setBalance(CORE, 1e18 + 999_999_999_999); // just under one more unit
        vault.setRate(1e18);

        assertEq(adapter.valuationInUSDC(), 1e6, "the sub-unit residue was reported");
    }

    function test_fuzz_valuationInUSDC_neverOverReports(uint256 shares, uint256 rate) public {
        shares = bound(shares, 0, 1e30);
        rate = bound(rate, 1e18, 10e18); // monotonic PPS, never below par
        vault.setBalance(CORE, shares);
        vault.setRate(rate);

        uint256 assets = vault.convertToAssets(shares);

        assertLe(adapter.valuationInUSDC() * 1e12, assets, "reported more than the position holds");
    }

    function test_constructor_rejectsZeroVault() public {
        vm.expectRevert(Errors.AYC__ZeroAddress.selector);
        new SUSDSAdapter(IERC4626(address(0)), CORE);
    }

    function test_constructor_rejectsZeroCore() public {
        vm.expectRevert(Errors.AYC__ZeroAddress.selector);
        new SUSDSAdapter(IERC4626(address(vault)), address(0));
    }

    function test_adapterBytecodeSize() public {
        vm.snapshotValue("SUSDSAdapter bytecode size", address(adapter).code.length);
        assertLe(address(adapter).code.length, 24_576);
    }

    function test_valuationInUSDC_gas() public {
        vault.setBalance(CORE, 1_000e18);
        vault.setRate(1.05e18);
        adapter.valuationInUSDC();
        vm.snapshotGasLastCall("SUSDSAdapter.valuationInUSDC");
    }
}
