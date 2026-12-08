// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AycFixture} from "test/Ayc.t.sol";

/// @notice The two launch venues on the Base fork, with Morpho Prime listed first and sUSDS second. Prime
/// reports `maxWithdraw` as zero, so the core asks it for the whole shortfall in one call
/// @dev The real Prime vault pays any amount the fork's markets hold, so its limit is simulated: a withdraw for
/// the first ask reverts, and any other amount reaches the real vault. sUSDS is listable, so it is the real
/// second venue.
contract AYCPartlyLiquidForkTest is AycFixture {
    uint256 internal constant PRIME_DEPLOYED = 30_000e6;
    uint256 internal constant SUSDS_DEPLOYED = 20_000e6;
    uint256 internal constant DRAW = 80_000e6;

    ERC4626Adapter internal prime;

    function setUp() public override {
        super.setUp();
        // The base fixture lists sUSDS alone. It is empty, so it can leave and join again behind Prime.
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

    function _withdrawCall(uint256 amount) internal view returns (bytes memory) {
        return abi.encodeWithSelector(IERC4626.withdraw.selector, amount, address(meta), address(prime));
    }

    function test_fork_primeReportsZeroAndIsListedFirst() public view {
        assertEq(meta.adapters(0), address(prime));
        assertEq(meta.adapters(1), address(adapter));
        assertEq(prime.withdrawableNow(), 0, "the real vault reports zero");
    }

    /// @dev Prime refuses the first ask, which is the whole 30,000 USDC the draw needs beyond idle. sUSDS then
    /// pays its position, and Prime pays the 10,000 that are left when it is asked again.
    function test_drawFloat_isPaidWhenPrimeRefusesTheFirstAskAndSusdsCoversPart() public {
        uint256 idleBefore = IERC20(Addresses.USDC).balanceOf(address(meta));
        assertEq(idleBefore, 100_000e6 - PRIME_DEPLOYED - SUSDS_DEPLOYED);
        uint256 need = DRAW - idleBefore;
        uint256 firstAsk = Math.min(need, prime.valuationInUSDC());
        vm.mockCallRevert(Addresses.MORPHO_PRIME_USDC, _withdrawCall(firstAsk), "limit");
        vm.expectCall(Addresses.MORPHO_PRIME_USDC, _withdrawCall(firstAsk), 1);
        uint256 primeBefore = prime.valuationInUSDC();

        vm.prank(lp);
        meta.drawFloat(DRAW);

        assertEq(IERC20(Addresses.USDC).balanceOf(lp), DRAW, "the draw was paid in full");
        assertEq(adapter.valuationInUSDC(), 0, "sUSDS paid its whole position");
        // sUSDS paid its position, so Prime paid what was left of the 30,000.
        uint256 primePaid = primeBefore - prime.valuationInUSDC();
        assertGt(primePaid, 9_990e6, "Prime paid the rest");
        assertLt(primePaid, 10_010e6, "Prime paid the rest");
    }

    /// @dev Control: a draw that Prime covers alone makes no call to sUSDS.
    function test_drawFloat_primePaysTheFirstAskAlone() public {
        vm.expectCall(address(adapter), abi.encodeWithSelector(BaseAYCAdapter.withdrawExact.selector), 0);
        vm.prank(lp);
        meta.drawFloat(DRAW - 1_000e6);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp), DRAW - 1_000e6);
    }
}
