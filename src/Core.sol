// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {FT} from "./FT.sol";
import {RT} from "./RT.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";
import {ICurveNGFactory} from "./interfaces/ICurveNGFactory.sol";

/// @notice The irreducible ViFi surface: mint and burn two legs against an oracle rate.
/// Everything else the POC needs is rented (DESIGN.md D4-D8).
contract Core {
    using SafeERC20 for IERC20;

    error DrawExceedsMax(uint256 requested, uint256 max);
    error NotDeployer();
    error FloatStrategyAlreadySet();
    error ZeroFloatStrategy();
    error NotFloatStrategy();
    error SsammPoolAlreadySet();

    IERC20 public immutable usdc;
    IRateSource public immutable rateSource;
    FT public immutable ft;
    RT public immutable rt;

    uint256 internal constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp

    IERC20 public immutable cngn;
    address public immutable curveFactory;
    IPoolManager public immutable poolManager;

    address public immutable deployer;

    /// @notice aU <= usdc.balanceOf(address(this)) always, never equal: split() also
    /// moves USDC into the core without touching aU, so the raw balance is not a valid
    /// stand-in for the float.
    uint256 public aU; // the float, USDC 6 dp

    /// @notice The Yearn float strategy (Task 9), the only address allowed to call
    /// putFloat/drawFloat. Zero until setFloatStrategy binds it.
    address public floatStrategy;

    /// @notice The FT/cNGN Curve stableswap-ng pool. Zero until openSsammPool deploys it.
    /// @dev The pool is its own ERC-20 LP token (DESIGN.md D10), so this address is the
    /// entire G-book: no wrapper, no registry, no claim ledger.
    address public ssammPool;

    modifier onlyFloatStrategy() {
        if (msg.sender != floatStrategy) revert NotFloatStrategy();
        _;
    }

    constructor(address usdc_, address cngn_, address rateSource_, address curveFactory_, address poolManager_) {
        usdc = IERC20(usdc_);
        cngn = IERC20(cngn_);
        rateSource = IRateSource(rateSource_);
        curveFactory = curveFactory_;
        poolManager = IPoolManager(poolManager_);
        deployer = msg.sender;
        ft = new FT("ViFi NGN", "vNGN", address(this));
        rt = new RT("ViFi NGN Reserve", "rNGN", address(this));
    }

    /// @notice One-time binding of the float strategy. The core is constructed before
    /// the strategy exists (the strategy's constructor takes the core), so this can't be
    /// a constructor argument. Callable only by the deploying address, and only once —
    /// the float custodies real USDC, so nothing may re-point it afterward.
    function setFloatStrategy(address strategy) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (floatStrategy != address(0)) revert FloatStrategyAlreadySet();
        if (strategy == address(0)) revert ZeroFloatStrategy();
        floatStrategy = strategy;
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

    /// @notice Opens the FT/cNGN ssAMM leg as a Curve stableswap-ng pool. Callable only by
    /// the deploying address, and only once — everything downstream (milestone 2's ssAMM
    /// swap leg, the G-book's NAV) reads ssammPool, so nothing may repoint it afterward.
    /// @dev The pool IS the LP token (a Curve NG pool is its own ERC-20), so no book
    /// contract exists: the LP balance is canon S_G (DESIGN.md D10).
    function openSsammPool(uint256 A, uint256 fee) external returns (address pool) {
        if (msg.sender != deployer) revert NotDeployer();
        if (ssammPool != address(0)) revert SsammPoolAlreadySet();
        address[] memory coins = new address[](2);
        coins[0] = address(ft);
        coins[1] = address(cngn);
        uint8[] memory assetTypes = new uint8[](2);
        bytes4[] memory methodIds = new bytes4[](2);
        address[] memory oracles = new address[](2);
        pool = ICurveNGFactory(curveFactory)
            .deploy_plain_pool(
                "ViFi NGN/cNGN", "vNGN-cNGN", coins, A, fee, 20000000000, 866, 0, assetTypes, methodIds, oracles
            );
        ssammPool = pool;
    }

    /// @notice Pulls USDC from the float strategy into the float.
    function putFloat(uint256 amount) external onlyFloatStrategy {
        aU += amount;
        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @notice Returns USDC from the float to the float strategy, bounded by maxDraw().
    /// @dev No separate "committed" counter: when the core later deploys float into a
    /// position, seedVpamm decrements aU and the value reappears as NAV_LP, which is
    /// what keeps nav() = A_U + Sum NAV_LP conserved across a deployment.
    function drawFloat(uint256 amount) external onlyFloatStrategy {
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
