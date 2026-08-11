// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ISSROracle} from "src/interfaces/ISSROracle.sol";
import {SUSDSOracleAdapter} from "src/SUSDSOracleAdapter.sol";
import {AYCRead} from "src/libraries/AYCRead.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice The adapter against the real sUSDS vault on Base.
/// @dev The unit suite proves the adapter's arithmetic against a mock whose
/// shape this file exists to check. Every assumption the mock encodes - that
/// sUSDS answers `balanceOf` and `convertToAssets`, that its price per share
/// sits at or above par, that the assets it returns are 18d - is a claim about
/// a contract we do not control, and a mock cannot falsify it. The valuation
/// feeds I7's custody bound, so a wrong assumption here is a solvency error
/// rather than a test failure.
///
/// Skips rather than fails without `RPC_BASE`, so a contributor without an
/// archive node still gets a green suite; CI injects it (AGENTS 11).
contract SUSDSOracleAdapterForkTest is Test {
    /// @dev Pinning makes the run reproducible, but serving a historical block
    /// needs an archive node, which a contributor may not have. So the pin is
    /// opt-in: set `FORK_BLOCK` for a reproducible run, leave it unset to fork
    /// at head. Every assertion below is written to hold at any block - it
    /// describes the contract's shape and the invariants its issuer maintains,
    /// never a particular balance - so head is a legitimate target here.
    address internal constant HOLDER = address(0xC0FFEE);

    IERC20 internal susds;
    ISSROracle internal oracle;
    SUSDSOracleAdapter internal adapter;

    function setUp() public {
        string memory rpc = vm.envOr("RPC_BASE", string(""));
        if (bytes(rpc).length == 0) return;

        uint256 pinned = vm.envOr("FORK_BLOCK", uint256(0));
        if (pinned == 0) {
            vm.createSelectFork(rpc);
        } else {
            vm.createSelectFork(rpc, pinned);
        }
        susds = IERC20(Addresses.SUSDS_BASE);
        oracle = ISSROracle(Addresses.SSR_ORACLE_BASE);
        adapter = new SUSDSOracleAdapter(susds, oracle, HOLDER);
    }

    modifier onFork() {
        if (address(adapter) == address(0)) {
            vm.skip(true);
        }
        _;
    }

    /// @dev The shape the adapter is written against, and the reason it is
    /// written that way. Base's sUSDS is a bridged ERC-20: it answers
    /// `totalSupply` and `balanceOf` but `asset` and `convertToAssets` revert,
    /// so the token cannot price itself and the oracle is not an optimization -
    /// it is the only source. An earlier version of this adapter called
    /// `convertToAssets` and this is the test that caught it.
    function test_fork_susdsCarriesNoVaultSurface() public onFork {
        assertGt(susds.totalSupply(), 0, "no supply on the fork");

        (bool hasAsset,) = address(susds).staticcall(abi.encodeWithSignature("asset()"));
        (bool hasConvert,) =
            address(susds).staticcall(abi.encodeWithSignature("convertToAssets(uint256)", uint256(1e18)));

        assertFalse(hasAsset, "the bridged token grew an asset()");
        assertFalse(hasConvert, "the bridged token grew a convertToAssets()");
    }

    /// @dev And the oracle does carry it.
    function test_fork_oracleAnswersTheRateTheAdapterReads() public onFork {
        assertGt(oracle.getConversionRate(), 0, "the oracle priced a share at nothing");
        assertGt(oracle.getRho(), 0, "the oracle has never synced");
    }

    /// @dev The survey records sUSDS's rate as monotonic and at or above par.
    /// The adapter takes USDS to USDC at par and floors, so a rate below one
    /// would make the valuation overstate the position - the one direction the
    /// haircut is not there to absorb.
    function test_fork_conversionRateIsAtOrAbovePar() public onFork {
        assertGe(oracle.getConversionRate(), 1e27, "the rate is below par");
    }

    /// @dev The whole adapter, end to end, against a real balance: deal shares
    /// to the holder and check the reported USDC matches the vault's own
    /// conversion, scaled and floored.
    function test_fork_valuationMatchesTheOraclesOwnRate() public onFork {
        deal(address(susds), HOLDER, 1_000e18, true);

        uint256 expected = (susds.balanceOf(HOLDER) * oracle.getConversionRate()) / 1e27 / 1e12;

        assertEq(adapter.valuationInUSDC(), expected, "the adapter diverged from the oracle");
        assertGe(adapter.valuationInUSDC(), 1_000e6, "a monotonic rate valued below par");
    }

    function test_fork_emptyPositionIsZero() public onFork {
        assertEq(adapter.valuationInUSDC(), 0, "an unfunded holder was valued");
    }

    /// @dev The containment boundary against a real adapter reading a real
    /// vault: the gas ceiling has to clear an honest mainnet read with room, or
    /// it would fail every close for cause rather than for abuse.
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
        vm.snapshotGasLastCall("SUSDSOracleAdapter.valuationInUSDC through AYCRead (Base fork)");
    }

    function readThroughBoundary(address a) external view returns (bool, uint256) {
        return AYCRead.valuationOf(a);
    }
}
