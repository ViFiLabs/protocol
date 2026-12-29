// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycFixture} from "test/Ayc.t.sol";

/// @notice The real launch venues on the Base fork, Morpho Prime first and sUSDS second. Each venue call the core
/// makes runs under a gas cap, so this suite measures the real cold calls at the pinned block against the launch
/// caps of `config.toml`: every one uses less than half of its venue's launch cap, and a payout that pulls from both
/// venues is paid under the transaction gas cap. The venues are listed at the suite caps, so the payout does not
/// depend on a launch cap
contract AYCVenueGasForkTest is AycFixture {
    uint256 internal constant TX_GAS = 16_777_216;
    uint256 internal constant PRIME_DEPLOYED = 30_000e6;
    uint256 internal constant SUSDS_DEPLOYED = 20_000e6;
    uint256 internal constant DRAW = 95_000e6;
    // The first venue's calls: 2 x 300,000 + 2 x 750,000 = 2,100,000 gas of caps, times 64/63
    uint256 internal constant FIRST_VENUE_FLOOR = 2_133_334;
    // A venue reads its gain ceiling from the core. Called directly here, it also pays to load the proxy's logic
    // slot (2,000 over warm) and the logic contract (2,500 over warm). A call from the core has paid both already
    uint256 internal constant COLD_PROXY_GAS = 4_500;

    ERC4626Adapter internal prime;

    function setUp() public override {
        super.setUp();
        meta.delistAdapter(address(adapter));
        prime = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        _listAboveTheRamp(
            meta,
            address(prime),
            DataTypes.AdmissionParams(
                40_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        _listAboveTheRamp(
            meta,
            address(adapter),
            DataTypes.AdmissionParams(
                25_000e6, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        _fillFloat(100_000e6);
        meta.deployIdle(address(prime), PRIME_DEPLOYED);
        meta.deployIdle(address(adapter), SUSDS_DEPLOYED);
    }

    /// @dev The gas the call used in its own frame, which is what a gas cap limits
    function _used() internal view returns (uint256) {
        return vm.lastFrameGas().gasTotalUsed;
    }

    function _launchReadCap(address venue) internal view returns (uint256) {
        return Deploy.resolveReadGas(vm.readFile("config.toml"), Addresses.BASE, venue);
    }

    function _launchWriteCap(address venue) internal view returns (uint256) {
        return Deploy.resolveWriteGas(vm.readFile("config.toml"), Addresses.BASE, venue);
    }

    function _assertReads(BaseAYCAdapter venue, uint256 launchCap) internal {
        venue.valuationInUSDC();
        assertLt(_used(), launchCap / 2 + COLD_PROXY_GAS, "valuationInUSDC uses under half the launch read cap");
        venue.priceUpdatedAt();
        assertLt(_used(), launchCap / 2, "priceUpdatedAt");
        venue.withdrawableNow();
        assertLt(_used(), launchCap / 2, "withdrawableNow");
        venue.principal();
        assertLt(_used(), launchCap / 2, "principal");
    }

    function test_fork_everyColdReadIsUnderHalfTheLaunchReadCap() public {
        _assertReads(prime, _launchReadCap(Addresses.MORPHO_PRIME_USDC));
        _assertReads(BaseAYCAdapter(address(adapter)), _launchReadCap(Addresses.SUSDS));
    }

    /// @dev A part pull and a pull of the whole position, on each venue. Each runs in its own transaction under
    /// the isolated run, so every slot it reads is cold
    function test_fork_everyColdWithdrawalIsUnderHalfTheLaunchWriteCap() public {
        BaseAYCAdapter[2] memory venues = [BaseAYCAdapter(address(prime)), BaseAYCAdapter(address(adapter))];
        uint256[2] memory caps = [_launchWriteCap(Addresses.MORPHO_PRIME_USDC), _launchWriteCap(Addresses.SUSDS)];
        for (uint256 i = 0; i < 2; i++) {
            vm.prank(address(meta));
            venues[i].withdrawExact(1_000e6, address(meta));
            assertLt(_used(), caps[i] / 2 + COLD_PROXY_GAS, "a part pull uses under half the launch write cap");
            uint256 live = venues[i].valuationInUSDC();
            vm.prank(address(meta));
            venues[i].withdrawExact(live, address(meta));
            assertLt(_used(), caps[i] / 2 + COLD_PROXY_GAS, "a full pull uses under half the launch write cap");
        }
    }

    /// @dev The vault draws more than idle holds, and both real venues pay, in a transaction at the gas cap
    function test_fork_aPayoutFromBothVenuesIsPaidUnderTheTransactionGasCap() public {
        vm.prank(lp);
        (bool ok,) = address(meta).call{gas: TX_GAS}(abi.encodeCall(meta.drawFloat, (DRAW)));
        assertTrue(ok);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), DRAW, "the draw was paid in full");
        // Idle held 50,000, Prime paid its 30,000 and sUSDS the other 15,000 of its 20,000
        assertApproxEqAbs(adapter.valuationInUSDC(), 5_000e6, 10e6, "sUSDS paid its part");
    }

    function test_fork_aPayoutBelowTheFloorRevertsAndAboveItPays() public {
        vm.prank(lp);
        (bool ok, bytes memory ret) =
            address(meta).call{gas: FIRST_VENUE_FLOOR - 100_000}(abi.encodeCall(meta.drawFloat, (DRAW)));
        assertFalse(ok);
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector);
        vm.prank(lp);
        (ok,) = address(meta).call{gas: FIRST_VENUE_FLOOR + 1_000_000}(abi.encodeCall(meta.drawFloat, (DRAW)));
        assertTrue(ok);
    }

    /// @dev The mark reads both real venues under their caps: neither goes silent
    function test_fork_theMarkReadsBothRealVenues() public {
        (bool ok,) = address(keeper).call{gas: TX_GAS}(abi.encodeCall(keeper.markYield, ()));
        assertTrue(ok);
        (, address[] memory unreadable,) = meta.aycStatus();
        assertEq(unreadable.length, 0, "neither real venue is silent");
    }
}
