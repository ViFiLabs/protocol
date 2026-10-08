// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Deploy} from "script/helpers/Deploy.sol";

contract CappedFloat is MockERC4626 {
    uint256 internal cap;

    constructor(IERC20 asset_) MockERC4626(asset_, "Capped float", "cFloat") {}

    function setCap(uint256 value) external {
        cap = value;
    }

    function maxDeposit(address) public view override returns (uint256) {
        return cap;
    }
}

contract FloatFundingWrapper {
    function quote(IERC4626 strategy, address lp, uint256 amount) external view returns (address, uint256) {
        return Deploy.checkFloatFunding(strategy, lp, amount);
    }
}

contract FundFloatTest is Test {
    MockUSDC internal usdc;
    CappedFloat internal strategy;
    FloatFundingWrapper internal wrapper;
    address internal lp = makeAddr("lp");

    function setUp() public {
        usdc = new MockUSDC();
        strategy = new CappedFloat(IERC20(address(usdc)));
        strategy.setCap(1_000e6);
        wrapper = new FloatFundingWrapper();
        usdc.mint(lp, 500e6);
    }

    function test_quote_checksBalanceAndCapacity() public view {
        (address asset, uint256 shares) = wrapper.quote(IERC4626(address(strategy)), lp, 100e6);
        assertEq(asset, address(usdc), "asset from strategy");
        assertGt(shares, 0, "shares quoted");
    }

    function test_quote_refusesShortBalance() public {
        vm.expectRevert(bytes("float balance"));
        wrapper.quote(IERC4626(address(strategy)), lp, 501e6);
    }

    function test_quote_refusesDepositAboveCapacity() public {
        strategy.setCap(50e6);
        vm.expectRevert(bytes("float maxDeposit"));
        wrapper.quote(IERC4626(address(strategy)), lp, 100e6);
    }
}
