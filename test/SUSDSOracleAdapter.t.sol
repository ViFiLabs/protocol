// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {SUSDSOracleAdapter} from "src/SUSDSOracleAdapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ISSROracle} from "src/interfaces/ISSROracle.sol";
import {Errors} from "src/utils/Errors.sol";
import {MockSSROracle, MockSavingsVault} from "test/utils/AYCMocks.sol";

/// @notice The first admitted yield asset's valuation.
/// @dev The containment around the read is measured in `libraries/AYCRead.t.sol`;
/// this is about the number itself and the two conversions that produce it.
contract SUSDSOracleAdapterTest is Test {
    address internal constant CORE = address(0xC0FFEE);

    MockSavingsVault internal vault;
    MockSSROracle internal oracle;
    SUSDSOracleAdapter internal adapter;

    function setUp() public {
        vault = new MockSavingsVault();
        oracle = new MockSSROracle();
        adapter = new SUSDSOracleAdapter(IERC20(address(vault)), ISSROracle(address(oracle)), CORE);
    }

    /// @dev At par the position is its share count, scaled 18d to USDC's 6d.
    function test_valuationInUSDC_atParIsTheScaledBalance() public {
        vault.setBalance(CORE, 1_000e18);
        oracle.setRate(1e27);

        assertEq(adapter.valuationInUSDC(), 1_000e6, "par valued wrong");
    }

    /// @dev The whole point of a rate-accruing asset: the same shares are worth
    /// more as the vault's price per share rises.
    function test_valuationInUSDC_followsThePricePerShare() public {
        vault.setBalance(CORE, 1_000e18);
        oracle.setRate(1.05e27);

        assertEq(adapter.valuationInUSDC(), 1_050e6, "the accrual was not picked up");
    }

    /// @dev It values the core's position, never its own. Under core-custody an
    /// adapter reading its own balance would report nothing, which is the bug
    /// this pins rather than a hypothetical.
    function test_valuationInUSDC_valuesTheCoreNotItself() public {
        vault.setBalance(address(adapter), 5_000e18);
        vault.setBalance(CORE, 1_000e18);
        oracle.setRate(1e27);

        assertEq(adapter.valuationInUSDC(), 1_000e6, "it valued its own balance");
    }

    function test_valuationInUSDC_emptyPositionIsZero() public {
        oracle.setRate(1e27);

        assertEq(adapter.valuationInUSDC(), 0);
    }

    /// @dev The 18d to 6d crossing floors, so the residue stays on the
    /// protocol's side: an adapter never over-reports through rounding.
    function test_valuationInUSDC_roundsDownAgainstItself() public {
        vault.setBalance(CORE, 1e18 + 999_999_999_999); // just under one more unit
        oracle.setRate(1e27);

        assertEq(adapter.valuationInUSDC(), 1e6, "the sub-unit residue was reported");
    }

    function test_fuzz_valuationInUSDC_neverOverReports(uint256 shares, uint256 rate) public {
        shares = bound(shares, 0, 1e30);
        rate = bound(rate, 1e27, 10e27); // monotonic rate, never below par
        vault.setBalance(CORE, shares);
        oracle.setRate(rate);

        uint256 assets = (shares * rate) / 1e27;

        assertLe(adapter.valuationInUSDC() * 1e12, assets, "reported more than the position holds");
    }

    function test_constructor_rejectsZeroToken() public {
        vm.expectRevert(Errors.AYC__ZeroAddress.selector);
        new SUSDSOracleAdapter(IERC20(address(0)), ISSROracle(address(oracle)), CORE);
    }

    function test_constructor_rejectsZeroOracle() public {
        vm.expectRevert(Errors.AYC__ZeroAddress.selector);
        new SUSDSOracleAdapter(IERC20(address(vault)), ISSROracle(address(0)), CORE);
    }

    function test_constructor_rejectsZeroCore() public {
        vm.expectRevert(Errors.AYC__ZeroAddress.selector);
        new SUSDSOracleAdapter(IERC20(address(vault)), ISSROracle(address(oracle)), address(0));
    }

    function test_adapterBytecodeSize() public {
        vm.snapshotValue("SUSDSOracleAdapter bytecode size", address(adapter).code.length);
        assertLe(address(adapter).code.length, 24_576);
    }

    function test_valuationInUSDC_gas() public {
        vault.setBalance(CORE, 1_000e18);
        oracle.setRate(1.05e27);
        adapter.valuationInUSDC();
        vm.snapshotGasLastCall("SUSDSOracleAdapter.valuationInUSDC");
    }
}
