// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {Core} from "src/Core.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AggregatorV3Interface} from "@chainlink/v0.8/shared/interfaces/AggregatorV3Interface.sol";

contract SplitTest is ForkFixture {
    Core internal core;

    function setUp() public override {
        super.setUp();
        core = new Core(
            Addresses.USDC,
            Addresses.CNGN,
            address(new ChainlinkRateSource(Addresses.NGN_USD_FEED)),
            Addresses.CURVE_NG_FACTORY,
            Addresses.POOL_MANAGER
        );
    }

    /// @dev The feed publishes USD per NGN at 8 dp; O_R is NGN per USD in WAD.
    /// At the pinned block the feed answers 75018, so O_R is 1e26/75018 ~= 1.333e21.
    function test_oR_isNgnPerUsdInWad() public view {
        uint256 oR = core.oR();
        assertGt(oR, 1_000e18, "sane lower bound");
        assertLt(oR, 2_000e18, "sane upper bound");
    }

    function test_split_mintsFtAtTheRate() public {
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), 1_000e6);
        (uint256 ftOut,) = core.split(1_000e6, lp);
        vm.stopPrank();

        // 1,000 USDC at O_R NGN/USD, USDC's 6 dp scaled to WAD.
        assertEq(ftOut, (1_000e6 * 1e12 * core.oR()) / 1e18, "FT out");

        // Independent derivation: read the feed's raw answer directly and invert it
        // ourselves, instead of going through core.oR() a second time. This is the
        // assertion that would actually catch a wrong formula in Core.split or in
        // ChainlinkRateSource.rate() — the line above only proves split() agrees with
        // oR(), which would pass even if both computed the same wrong thing.
        (, int256 answer,,,) = AggregatorV3Interface(Addresses.NGN_USD_FEED).latestRoundData();
        uint8 feedDecimals = AggregatorV3Interface(Addresses.NGN_USD_FEED).decimals();
        // independentOR = NGN per USD in WAD, derived straight from the raw feed answer.
        uint256 independentOR = (1e18 * (10 ** feedDecimals)) / uint256(answer);
        uint256 expectedFtOut = (1_000e6 * 1e12 * independentOR) / 1e18;
        assertEq(ftOut, expectedFtOut, "FT out matches independently-derived rate");
        // Sanity: at the pinned block the feed answers 75018 at 8dp, so 1,000 USDC
        // should mint on the order of 1.33 million FT.
        assertApproxEqRel(ftOut, 1_333_000e18, 0.01e18, "FT out is ~1.33M at the pinned block");

        assertEq(core.ft().balanceOf(lp), ftOut, "FT credited");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), 1_000e6, "USDC custodied");
    }
}
