// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SUSDSVaultAdapter} from "src/SUSDSVaultAdapter.sol";
import {AYCRead} from "src/libraries/AYCRead.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice The vault adapter against the real sUSDS on Ethereum mainnet.
/// @dev The twin of `SUSDSOracleAdapter.fork.t.sol`, and the pair is the point:
/// the same asset carries a different surface per chain, so each suite asserts
/// its own chain's shape. This one proves sUSDS here IS a vault - `asset` and
/// `convertToAssets` answer - which is exactly what the Base suite proves is
/// absent there. Read together they are why two adapters exist rather than one.
///
/// Skips rather than fails without `RPC_MAINNET`, so a contributor without a
/// node still gets a green suite. Local-only: no buildspec injects
/// `RPC_MAINNET`, so this suite runs only where an operator sets it.
contract SUSDSVaultAdapterForkTest is Test {
    address internal constant HOLDER = address(0xC0FFEE);

    IERC4626 internal susds;
    SUSDSVaultAdapter internal adapter;

    function setUp() public {
        string memory rpc = vm.envOr("RPC_MAINNET", string(""));
        if (bytes(rpc).length == 0) return;

        uint256 pinned = vm.envOr("FORK_BLOCK", uint256(0));
        if (pinned == 0) {
            vm.createSelectFork(rpc);
        } else {
            vm.createSelectFork(rpc, pinned);
        }

        susds = IERC4626(Addresses.SUSDS_MAINNET);
        adapter = new SUSDSVaultAdapter(susds, HOLDER);
    }

    modifier onFork() {
        if (address(adapter) == address(0)) {
            vm.skip(true);
        }
        _;
    }

    /// @dev The surface this adapter is written against, and the one the
    /// bridged token on Base does not have.
    function test_fork_susdsIsARealVaultHere() public onFork {
        assertGt(susds.totalSupply(), 0, "no supply on the fork");
        assertEq(susds.decimals(), 18, "shares are not 18d");
        assertEq(susds.asset(), Addresses.USDS_MAINNET, "the vault's asset is not USDS");
        assertEq(IERC20Metadata(susds.asset()).decimals(), 18, "assets are not 18d");
        assertGt(susds.convertToAssets(1e18), 0, "the vault priced a share at nothing");
    }

    /// @dev The survey records sUSDS's price per share as monotonic and at or
    /// above par. The adapter takes USDS to USDC at par and floors, so a share
    /// price below one would make the valuation overstate the position - the
    /// one direction the haircut is not there to absorb.
    function test_fork_pricePerShareIsAtOrAbovePar() public onFork {
        assertGe(susds.convertToAssets(1e18), 1e18, "price per share is below par");
    }

    function test_fork_valuationMatchesTheVaultsOwnConversion() public onFork {
        deal(address(susds), HOLDER, 1_000e18, true);

        uint256 expected = susds.convertToAssets(susds.balanceOf(HOLDER)) / 1e12;

        assertEq(adapter.valuationInUSDC(), expected, "the adapter diverged from the vault");
        assertGe(adapter.valuationInUSDC(), 1_000e6, "a monotonic vault valued below par");
    }

    function test_fork_emptyPositionIsZero() public onFork {
        assertEq(adapter.valuationInUSDC(), 0, "an unfunded holder was valued");
    }

    /// @dev The containment budget has to clear an honest read on a real vault,
    /// or it would fail every close for cause rather than for abuse.
    function test_fork_honestReadFitsWithinTheContainmentBudget() public onFork {
        deal(address(susds), HOLDER, 1_000e18, true);

        (bool ok, uint256 value) = this.readThroughBoundary(address(adapter));

        assertTrue(ok, "the real adapter did not fit its gas budget");
        assertGt(value, 0);

        // The margin, recorded rather than merely passed. sUSDS sits behind an
        // ERC1967Proxy, so Sky can make this read arbitrarily more expensive
        // under us; asserting `ok` alone would keep passing right up until it
        // stopped. `FORGE_SNAPSHOT_CHECK` turns an erosion into a review
        // artifact (AGENTS 11).
        vm.snapshotGasLastCall("SUSDSVaultAdapter.valuationInUSDC through AYCRead (mainnet fork)");
    }

    function readThroughBoundary(address a) external view returns (bool, uint256) {
        return AYCRead.valuationOf(a);
    }
}
