// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IERC20Decimals {
    function decimals() external view returns (uint8);
}

/// @notice The rules the code assumes of every rwaFiat token, checked on cNGN, the only rwaFiat
/// set for Base mainnet (issue #308).
/// @dev The ssAMM book records the amount it asks for. It never compares balances before and after.
/// A token that takes a fee, burns on transfer or rebases would leave the book out of step with
/// what the PoolManager holds. These tests read the real cNGN code on the pinned fork.
contract RwaFiatTest is ForkFixture {
    IERC20 internal constant FIAT = IERC20(Addresses.CNGN);

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    /// @dev No fee and no burn: the receiver gets the whole amount and the supply does not move.
    function testFuzz_transfer_deliversTheFullAmount(uint256 amount) public {
        amount = bound(amount, 1, 1e24);
        fundCNGN(alice, amount);
        uint256 supply = FIAT.totalSupply();

        vm.prank(alice);
        assertTrue(FIAT.transfer(bob, amount));

        assertEq(FIAT.balanceOf(alice), 0, "the sender paid the whole amount");
        assertEq(FIAT.balanceOf(bob), amount, "the receiver got the whole amount");
        assertEq(FIAT.totalSupply(), supply, "nothing was burned");
    }

    /// @dev The same through an allowance, which is how the keeper and the PoolManager pull it.
    function testFuzz_transferFrom_deliversTheFullAmount(uint256 amount) public {
        amount = bound(amount, 1, 1e24);
        fundCNGN(alice, amount);
        uint256 supply = FIAT.totalSupply();

        vm.prank(alice);
        FIAT.approve(address(this), amount);
        assertTrue(FIAT.transferFrom(alice, bob, amount));

        assertEq(FIAT.balanceOf(alice), 0, "the owner paid the whole amount");
        assertEq(FIAT.balanceOf(bob), amount, "the receiver got the whole amount");
        assertEq(FIAT.totalSupply(), supply, "nothing was burned");
    }

    /// @dev No rebase: a year and a million blocks change no balance and not the supply.
    function test_balances_doNotRebase() public {
        fundCNGN(alice, 1_000e6);
        uint256 supply = FIAT.totalSupply();

        vm.warp(block.timestamp + 365 days);
        vm.roll(block.number + 1_000_000);

        assertEq(FIAT.balanceOf(alice), 1_000e6, "the balance is where it was");
        assertEq(FIAT.totalSupply(), supply, "and so is the supply");
    }

    /// @dev The factory refuses more than 18 decimals (`UnsupportedDecimals`).
    function test_decimals_areAtMost18() public view {
        assertLe(IERC20Decimals(Addresses.CNGN).decimals(), 18);
    }
}
