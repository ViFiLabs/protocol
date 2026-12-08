// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";

interface IERC20Balance {
    function balanceOf(address account) external view returns (uint256);
}

/// @dev Proves the fixture's funding helpers actually land a balance on-chain, rather
/// than assuming `deal` succeeds for every token (some non-standard ERC-20 storage
/// layouts make `deal`'s direct slot write silently produce the wrong balance).
contract ForkFixtureTest is ForkFixture {
    function test_fundUSDC() public {
        uint256 amount = 1_000_000e6; // 1,000,000 USDC (6 decimals)
        fundUSDC(lp, amount);
        assertEq(IERC20Balance(Addresses.USDC).balanceOf(lp), amount, "USDC balance did not land");
    }

    function test_fundCNGN() public {
        uint256 amount = 10_000_000e6; // 10,000,000 cNGN (6 decimals) — genesis LP scale
        fundCNGN(issuer, amount);
        assertEq(IERC20Balance(Addresses.CNGN).balanceOf(issuer), amount, "cNGN balance did not land");
    }
}
