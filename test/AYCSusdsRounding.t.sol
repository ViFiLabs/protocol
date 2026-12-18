// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {AYC_WITHDRAW_FRICTION_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {AdapterRegistryMock} from "test/utils/AdapterRegistryMock.sol";
import {ForkFixture} from "test/ForkFixture.sol";

/// @notice The rate sUSDS is priced with inside PSM3.
interface IConversionRate {
    function getConversionRate() external view returns (uint256);
}

/// @notice The sUSDS venue on the Base fork: its quote is the exact floor of the position's value, and a pull
/// consumes at most the USDC it pays plus the withdrawal tolerance, over random deposits, accrual time,
/// donations and pull sizes.
contract AYCSusdsRoundingTest is ForkFixture {
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;
    // The conversion rate has 27 decimals and sUSDS has 18, so a quote divides by 1e39.
    uint256 internal constant RATE_UNIT = 1e39;

    IERC20 internal constant USDC_TOKEN = IERC20(Addresses.USDC);
    IERC20 internal constant SUSDS_TOKEN = IERC20(Addresses.SUSDS);
    IPSM3 internal constant PSM = IPSM3(Addresses.PSM3);

    SusdsAdapter internal adapter;
    address internal registry;

    function setUp() public override {
        super.setUp();
        registry = address(new AdapterRegistryMock(MAX_PREMIUM_BPS));
        adapter = new SusdsAdapter(registry, Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, MAX_PREMIUM_BPS);
    }

    /// @dev Unoptimized, 1,000 runs took 1.69 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_withdrawExact_consumptionAndQuoteStayWithinTheBound(
        uint256 amountSeed,
        uint256 timeSeed,
        uint256 pullSeed,
        uint256 donationSeed
    ) public {
        uint256 amount = bound(amountSeed, 1e6, 500_000e6);
        fundUSDC(registry, amount);
        vm.startPrank(registry);
        USDC_TOKEN.approve(address(adapter), amount);
        adapter.deposit(amount);
        vm.stopPrank();

        vm.warp(vm.getBlockTimestamp() + bound(timeSeed, 0, 400 days));
        // Two draws in three add a donation of up to 30% of the position, which pushes the value toward the ceiling.
        uint256 donation = bound(donationSeed, 0, 2) == 0 ? 0 : (amount * bound(donationSeed, 1, 3_000)) / 10_000;
        if (donation != 0) {
            fundUSDC(address(this), donation);
            USDC_TOKEN.approve(Addresses.PSM3, donation);
            PSM.swapExactIn(Addresses.USDC, Addresses.SUSDS, donation, 0, address(adapter), 0);
        }

        for (uint256 i = 0; i < 4; i++) {
            uint256 value = adapter.valuationInUSDC();
            if (value < 2) break;
            uint256 pull = bound(uint256(keccak256(abi.encode(pullSeed, i))), 1, value - 1);
            if (i % 2 == 0) pull = bound(pull, 1, 100);
            vm.prank(registry);
            uint256 consumed = adapter.withdrawExact(pull, registry);
            assertLe(consumed > pull ? consumed - pull : 0, AYC_WITHDRAW_FRICTION_MAX, "consumption above bound");
        }

        uint256 rate = IConversionRate(PSM.rateProvider()).getConversionRate();
        uint256 balance = SUSDS_TOKEN.balanceOf(address(adapter));
        uint256 exact = balance * rate;
        uint256 quote = PSM.previewSwapExactIn(Addresses.SUSDS, Addresses.USDC, balance);
        assertLt(exact - quote * RATE_UNIT, RATE_UNIT, "quote below exact by less than one unit");
        assertEq(exact / RATE_UNIT, quote, "quote equals the floor of the exact value");
    }
}
