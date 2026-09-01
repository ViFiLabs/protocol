// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "src/Addresses.sol";

/// @notice Pinned Base mainnet fork plus funded actors. Every POC test inherits this.
/// @dev The block is pinned so a rerun is reproducible: the Chainlink answer, the sUSDS
/// price and the Curve virtual price are all block-dependent.
abstract contract ForkFixture is Test {
    address internal issuer = makeAddr("issuer");
    address internal lp = makeAddr("lp");

    function setUp() public virtual {
        vm.createSelectFork(vm.envString("RPC_BASE"), Addresses.FORK_BLOCK);
    }

    /// @dev `deal` writes the balance slot directly; the `true` flag also adjusts
    /// totalSupply, which keeps a token's own invariants intact.
    function fundUSDC(address to, uint256 amount) internal {
        deal(Addresses.USDC, to, amount, true);
    }

    function fundCNGN(address to, uint256 amount) internal {
        deal(Addresses.CNGN, to, amount, true);
    }
}
