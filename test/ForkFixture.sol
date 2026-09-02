// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "src/Addresses.sol";

/// @notice Pinned Base mainnet fork plus funded actors. Every POC test that needs a fork
/// inherits this - 49 of the suite's 55. The exception is `test/Tokens.t.sol`, which is
/// plain `Test` over FT and RT and selects no fork.
/// @dev The block is pinned so a rerun is reproducible: the Chainlink answer, the sUSDS
/// price and the Curve virtual price are all block-dependent.
/// @dev Deliberate departure from the documented `vm.envOr`-and-skip fork pattern
/// (foundry.toml's `[rpc_endpoints]` comment): there, fork tests are a subset of the
/// suite, so skipping when the RPC is unset still leaves a meaningful green run.
/// Here every test that inherits this fixture forks - skipping would let almost the
/// whole suite report green while asserting nothing, and a misconfigured CI run would
/// read as success. Failing loudly on an unset `RPC_BASE` is correct for this fixture
/// specifically.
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
