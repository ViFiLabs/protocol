// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN} from "src/interfaces/IBaseAYCAdapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycFixture} from "test/Ayc.t.sol";

/// @notice The real launch venues on the Base fork, Morpho Prime first and sUSDS second. Each venue call the core
/// makes runs under a fixed gas cap, so this suite measures the real cold calls against it: every one uses less
/// than half the cap, and a payout that pulls from both venues is paid under the transaction gas cap
contract AYCVenueGasForkTest is AycFixture {
    uint256 internal constant TX_GAS = 16_777_216;
    uint256 internal constant PRIME_DEPLOYED = 30_000e6;
    uint256 internal constant SUSDS_DEPLOYED = 20_000e6;
    uint256 internal constant DRAW = 95_000e6;
    // Two venues: 2 x (2 x 300,000 + 2 x 750,000) + (2 x 300,000 + 750,000) = 5,550,000 gas of caps
    uint256 internal constant TWO_VENUE_FLOOR = 5_638_096;

    ERC4626Adapter internal prime;

    function setUp() public override {
        super.setUp();
        meta.delistAdapter(address(adapter));
        prime = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        _listAboveTheRamp(
            meta,
            address(prime),
            DataTypes.AdmissionParams(40_000e6, MAX_GAIN_BPS, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
        );
        _listAboveTheRamp(
            meta,
            address(adapter),
            DataTypes.AdmissionParams(25_000e6, MAX_GAIN_BPS, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
        );
        _fillFloat(100_000e6);
        meta.deployIdle(address(prime), PRIME_DEPLOYED);
        meta.deployIdle(address(adapter), SUSDS_DEPLOYED);
    }

    /// @dev The gas the call used in its own frame, which is what a gas cap limits
    function _used() internal view returns (uint256) {
        return vm.lastFrameGas().gasTotalUsed;
    }

    function _assertReads(BaseAYCAdapter venue) internal {
        venue.valuationInUSDC();
        assertLt(_used(), AYC_READ_GAS_MIN / 2, "valuationInUSDC uses under half the read cap");
        venue.priceUpdatedAt();
        assertLt(_used(), AYC_READ_GAS_MIN / 2, "priceUpdatedAt");
        venue.withdrawableNow();
        assertLt(_used(), AYC_READ_GAS_MIN / 2, "withdrawableNow");
        venue.principal();
        assertLt(_used(), AYC_READ_GAS_MIN / 2, "principal");
    }

    function test_fork_everyColdReadIsUnderHalfTheReadCap() public {
        _assertReads(prime);
        _assertReads(BaseAYCAdapter(address(adapter)));
    }

    /// @dev A part pull and a pull of the whole position, on each venue. Each runs in its own transaction under
    /// the isolated run, so every slot it reads is cold
    function test_fork_everyColdWithdrawalIsUnderHalfTheWriteCap() public {
        BaseAYCAdapter[2] memory venues = [BaseAYCAdapter(address(prime)), BaseAYCAdapter(address(adapter))];
        for (uint256 i = 0; i < 2; i++) {
            vm.prank(address(meta));
            venues[i].withdrawExact(1_000e6, address(meta));
            assertLt(_used(), AYC_WRITE_GAS_MIN / 2, "a part pull uses under half the write cap");
            uint256 live = venues[i].valuationInUSDC();
            vm.prank(address(meta));
            venues[i].withdrawExact(live, address(meta));
            assertLt(_used(), AYC_WRITE_GAS_MIN / 2, "a full pull uses under half the write cap");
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
            address(meta).call{gas: TWO_VENUE_FLOOR - 1_000_000}(abi.encodeCall(meta.drawFloat, (DRAW)));
        assertFalse(ok);
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector);
        vm.prank(lp);
        (ok,) = address(meta).call{gas: TWO_VENUE_FLOOR + 1_000_000}(abi.encodeCall(meta.drawFloat, (DRAW)));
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
