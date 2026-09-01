// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {FT} from "./FT.sol";
import {RT} from "./RT.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";

/// @notice The irreducible ViFi surface: mint and burn two legs against an oracle rate.
/// Everything else the POC needs is rented (DESIGN.md D4-D8).
contract Core {
    using SafeERC20 for IERC20;

    error DrawExceedsMax(uint256 requested, uint256 max);

    IERC20 public immutable usdc;
    IRateSource public immutable rateSource;
    FT public immutable ft;
    RT public immutable rt;

    uint256 internal constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp

    IERC20 public immutable cngn;
    address public immutable curveFactory;
    IPoolManager public immutable poolManager;

    uint256 public aU; // the float, USDC 6 dp

    constructor(address usdc_, address cngn_, address rateSource_, address curveFactory_, address poolManager_) {
        usdc = IERC20(usdc_);
        cngn = IERC20(cngn_);
        rateSource = IRateSource(rateSource_);
        curveFactory = curveFactory_;
        poolManager = IPoolManager(poolManager_);
        ft = new FT("ViFi NGN", "vNGN", address(this));
        rt = new RT("ViFi NGN Reserve", "rNGN", address(this));
    }

    /// @notice O_R, NGN per USD, WAD.
    function oR() public view returns (uint256) {
        return rateSource.rate();
    }

    /// @notice Splits USDC into the two legs at the live rate.
    /// @dev lambda is fixed at WAD for milestone 1: the funding rule that varies it is
    /// milestone 2 work, and pinning it keeps genesis closed-form.
    function split(uint256 usdcIn, address to) external returns (uint256 ftOut, uint256 rtOut) {
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        uint256 wad = usdcIn * USDC_TO_WAD;
        ftOut = (wad * oR()) / 1e18;
        rtOut = wad;
        ft.mint(to, ftOut);
        rt.mint(to, rtOut);
    }

    /// @notice Pulls USDC from the caller into the float.
    function putFloat(uint256 amount) external {
        usdc.safeTransferFrom(msg.sender, address(this), amount);
        aU += amount;
    }

    /// @notice Returns USDC from the float to the caller, bounded by maxDraw().
    /// @dev No separate "committed" counter: when the core later deploys float into a
    /// position, seedVpamm decrements aU and the value reappears as NAV_LP, which is
    /// what keeps nav() = A_U + Sum NAV_LP conserved across a deployment.
    function drawFloat(uint256 amount) external {
        uint256 max = maxDraw();
        if (amount > max) revert DrawExceedsMax(amount, max);
        aU -= amount;
        usdc.safeTransfer(msg.sender, amount);
    }

    /// @notice How much of the float may leave right now.
    function maxDraw() public view returns (uint256) {
        return aU;
    }
}
