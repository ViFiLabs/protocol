// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {Core} from "src/Core.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {ICurvePool} from "src/interfaces/ICurvePool.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract GenesisTest is ForkFixture {
    Core internal core;

    // Task 3's probe (test_curveAcceptsZeroFee in Probes.t.sol): the factory accepted a
    // literal zero fee and the deployed pool's own fee() read back 0.
    uint256 internal constant CURVE_FEE = 0;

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

    /// @dev protocol#50: the Issuer is the first Guarantor and seeds the book 1:1,
    /// so S_G > 0 from birth and the first-deposit inflation surface closes at genesis.
    function test_genesis_issuerSeedsTheBookOneToOne() public {
        address pool = core.openSsammPool(100, CURVE_FEE);
        assertTrue(pool != address(0), "pool created");

        // The Issuer needs both legs: FT from a split, cNGN from the chain.
        // 10,000 USDC at the pinned block's O_R (~1,333 NGN/USD) splits into ~13.33M FT,
        // so the cNGN leg needs ~13.33M cNGN, not the 10M a naive round number suggests
        // (found running this test: 10M reverted with "transfer amount exceeds balance").
        fundUSDC(issuer, 10_000e6);
        fundCNGN(issuer, 20_000_000e6);
        vm.startPrank(issuer);
        IERC20(Addresses.USDC).approve(address(core), 10_000e6);
        (uint256 ftOut,) = core.split(10_000e6, issuer);

        uint256 cngnLeg = ftOut / 1e12; // FT is WAD, cNGN is 6 dp
        IERC20(address(core.ft())).approve(pool, ftOut);
        IERC20(Addresses.CNGN).approve(pool, cngnLeg);
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = ftOut;
        amounts[1] = cngnLeg;
        uint256 sG = ICurvePool(pool).add_liquidity(amounts, 0);
        vm.stopPrank();

        emit log_named_address("ssAMM pool", pool);
        emit log_named_uint("S_G (Issuer LP balance)", sG);
        emit log_named_uint("get_virtual_price()", ICurvePool(pool).get_virtual_price());

        assertGt(sG, 0, "S_G > 0 from birth");
        assertEq(ICurvePool(pool).balanceOf(issuer), sG, "Issuer holds S_G");
        assertApproxEqRel(ICurvePool(pool).get_virtual_price(), 1e18, 1e15, "opens at parity");

        // get_virtual_price() alone does NOT prove parity: Curve mints LP == D on a
        // pool's very first add_liquidity, so virtual_price reads ~1e18 for ANY opening
        // deposit, balanced or not (verified: a deliberately 3x-lopsided cNGN seed on
        // this same pool still read exactly 1e18). The assertion above is the brief's
        // check and stays, but the real 1:1-value proof is the pool's own custodied
        // balances, scaled to a common unit and compared directly.
        assertEq(ICurvePool(pool).coins(0), address(core.ft()), "coin 0 is FT");
        assertEq(ICurvePool(pool).coins(1), Addresses.CNGN, "coin 1 is cNGN");
        uint256 ftHeld = IERC20(address(core.ft())).balanceOf(pool);
        uint256 cngnHeldInWad = IERC20(Addresses.CNGN).balanceOf(pool) * 1e12;
        assertEq(ftHeld, ftOut, "pool custodies the full FT leg");
        // Off by less than 1e12 (one unit of cNGN's 6dp precision): cngnLeg = ftOut / 1e12
        // truncates FT's sub-cNGN-precision dust, so exact equality is the wrong bar here.
        assertApproxEqAbs(cngnHeldInWad, ftHeld, 1e12, "cNGN leg equals the FT leg in value: genuine 1:1 seed");
    }

    /// @dev setUp's `new Core(...)` makes this test contract the deployer, so any other
    /// address — including a funded, otherwise-legitimate actor like the Issuer — must be
    /// refused. Mirrors FloatTest's test_setFloatStrategy_revertsIfNotDeployer for the
    /// same reason: ssammPool feeds milestone 2's swap leg and the G-book's NAV, so an
    /// arbitrary caller must not be able to point it at a pool of their choosing.
    function test_openSsammPool_revertsIfNotDeployer() public {
        vm.prank(issuer);
        vm.expectRevert(Core.NotDeployer.selector);
        core.openSsammPool(100, CURVE_FEE);
    }

    /// @dev The deployer itself is refused a second time too: ssammPool is set-once, the
    /// same shape as setFloatStrategy's FloatStrategyAlreadySet guard.
    function test_openSsammPool_revertsIfAlreadySet() public {
        core.openSsammPool(100, CURVE_FEE);
        vm.expectRevert(Core.SsammPoolAlreadySet.selector);
        core.openSsammPool(100, CURVE_FEE);
    }
}
