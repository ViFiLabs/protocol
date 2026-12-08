// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AycFixture} from "test/Ayc.t.sol";

/// @notice The gas the real launch venues use in each call the core caps, measured against the cap the venue is
/// listed with. Run it at the chain head, not at the pinned block, so a venue that grows heavier shows before the
/// cap bites: set VIFI_FORK_LATEST to read the latest block.
/// @dev Each call runs cold in its own transaction under the isolated run, and the gas is the callee frame's own,
/// which is what a gas cap limits. Every ratio is logged. A ratio at or above the warning share prints a warning,
/// and one above the failure share fails the test, so the Curator can raise the cap before the venue reads as
/// silent or refuses a payout.
contract AYCGasMonitorTest is AycFixture {
    uint256 internal constant BPS = 10_000;
    // 60% of the cap
    uint256 internal constant WARN_BPS = 6_000;
    // 75% of the cap
    uint256 internal constant FAIL_BPS = 7_500;
    uint256 internal constant PRIME_DEPLOYED = 30_000e6;
    uint256 internal constant SUSDS_DEPLOYED = 20_000e6;
    uint256 internal constant SMALL_PULL = 1_000e6;
    // The near-full pull leaves one percent of the position
    uint256 internal constant NEAR_FULL_KEEP_BPS = 100;

    ERC4626Adapter internal prime;
    bool internal overFailShare;

    /// @dev Forks the chain head when VIFI_FORK_LATEST is set, and the pinned block otherwise
    function _forkBlock() internal override returns (uint256) {
        if (!vm.envOr("VIFI_FORK_LATEST", false)) return super._forkBlock();
        vm.selectFork(vm.createFork(vm.envString("RPC_BASE")));
        return block.number;
    }

    function setUp() public override {
        super.setUp();
        string memory toml = vm.readFile("config.toml");
        meta.delistAdapter(address(adapter));
        prime = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        _listAboveTheRamp(
            meta,
            address(prime),
            DataTypes.AdmissionParams(
                40_000e6,
                MAX_GAIN_BPS,
                TEST_GAIN_RATE_BPS,
                21 days,
                7 days,
                Deploy.resolveReadGas(toml, Addresses.BASE, Addresses.MORPHO_PRIME_USDC),
                Deploy.resolveWriteGas(toml, Addresses.BASE, Addresses.MORPHO_PRIME_USDC)
            )
        );
        _listAboveTheRamp(
            meta,
            address(adapter),
            DataTypes.AdmissionParams(
                25_000e6,
                MAX_GAIN_BPS,
                TEST_GAIN_RATE_BPS,
                21 days,
                7 days,
                Deploy.resolveReadGas(toml, Addresses.BASE, Addresses.SUSDS),
                Deploy.resolveWriteGas(toml, Addresses.BASE, Addresses.SUSDS)
            )
        );
        _fillFloat(100_000e6);
        meta.deployIdle(address(prime), PRIME_DEPLOYED);
        meta.deployIdle(address(adapter), SUSDS_DEPLOYED);
    }

    /// @dev Logs the ratio of the last call's own frame gas to the cap, and records a breach of the failure share
    function _record(string memory venue, string memory call, uint256 cap) internal {
        uint256 used = vm.lastFrameGas().gasTotalUsed;
        uint256 bps = used * BPS / cap;
        console.log(string.concat(venue, " ", call, ": ", vm.toString(used), " of ", vm.toString(cap), " gas"));
        console.log(string.concat("  ratio ", vm.toString(bps), " bps"));
        if (bps >= WARN_BPS) {
            console.log(string.concat("  WARNING: ", venue, " ", call, " is at 60% of its cap or more"));
        }
        if (used * BPS > FAIL_BPS * cap) {
            console.log(string.concat("  FAIL: ", venue, " ", call, " is above 75% of its cap"));
            overFailShare = true;
        }
    }

    function _reads(string memory name, BaseAYCAdapter venue) internal {
        uint256 cap = meta.admissionParams(address(venue)).readGas;
        venue.valuationInUSDC();
        _record(name, "valuationInUSDC", cap);
        venue.priceUpdatedAt();
        _record(name, "priceUpdatedAt", cap);
        venue.withdrawableNow();
        _record(name, "withdrawableNow", cap);
        venue.principal();
        _record(name, "principal", cap);
    }

    function _pull(string memory name, string memory call, BaseAYCAdapter venue, uint256 amount) internal {
        uint256 cap = meta.admissionParams(address(venue)).writeGas;
        vm.prank(address(meta));
        venue.withdrawExact(amount, address(meta));
        _record(name, call, cap);
    }

    function _writes(string memory name, BaseAYCAdapter venue) internal {
        _pull(name, "withdrawExact small pull", venue, SMALL_PULL);
        uint256 live = venue.valuationInUSDC();
        _pull(name, "withdrawExact near-full pull", venue, live * (BPS - NEAR_FULL_KEEP_BPS) / BPS);
        _pull(name, "withdrawExact full pull", venue, venue.valuationInUSDC());
    }

    /// @dev Reads and withdrawals of both venues at the block the run forks. Every ratio is logged first, so a
    /// failure shows all of them
    function test_fork_everyColdCallIsUnderTheFailShareOfItsVenueCap() public {
        console.log(string.concat("block ", vm.toString(block.number)));
        _reads("Prime", prime);
        _reads("sUSDS", BaseAYCAdapter(address(adapter)));
        _writes("Prime", prime);
        _writes("sUSDS", BaseAYCAdapter(address(adapter)));
        assertFalse(overFailShare, "a venue call is above 75% of its gas cap: raise the cap with stepAdapterCap");
    }
}
