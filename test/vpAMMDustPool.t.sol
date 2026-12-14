// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {VpammReads} from "test/utils/VpammReads.sol";

/// @notice The vpAMM through the real core when its reserves run down to dust or to nothing: what prices the
/// pool, what the core can still do, and how a refill lands
contract vpAMMDustPoolTest is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiLens internal lens;
    ViFiFactory internal factory;
    address internal rateSource;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant GENESIS_HUB = 50_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant ADD = 10_000e6;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        lens = _deployLens(meta);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Helpers                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _genesis() internal returns (bytes32 id) {
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(1_000)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        meta.pushToHub(id, GENESIS_HUB);
    }

    /// @dev A currency whose circulating fiat has all gone back into the core: the Issuer takes its genesis
    /// book out and sells every fiat token back. Nothing is then owed to a seller, so the pool's whole redemption
    /// reserve may be removed
    function _drained() internal returns (bytes32 id) {
        id = _genesis();
        DataTypes.Currency memory c = meta.currency(id);
        _exitGenesisBook(meta, id);
        uint256 held = c.ft.balanceOf(issuer);
        TestSwapper seller = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vm.prank(issuer);
        c.ft.transfer(address(seller), held);
        seller.contraction(id, held, address(seller));
    }

    /// @dev The pool's live reserves, redemption tokens then fiat
    function _legs(bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(id);
        return VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
    }

    /// @dev The pair the pool's price is read from, redemption tokens then fiat
    function _priceLegs(bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(id);
        return VpammReads.priceReserves(c.vpammKey, c.ftIsCurrency0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Refilling a dust pool                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Removes all but `left` wei of redemption tokens from a drained pool, then adds depth through the
    /// keeper inside a band that holds only the stored price, and checks the slice the core pushed
    function _refillAfterLeaving(uint256 left) internal {
        bytes32 id = _drained();
        (uint256 xR0, uint256 yF0) = _legs(id);
        keeper.removeDepth(id, xR0 - left);

        (uint256 xL, uint256 yL) = _legs(id);
        assertEq(xL, left, "the pool is left with the dust");
        assertTrue(yL * xR0 != xL * yF0, "its live ratio is not the pool's price");
        (uint256 px, uint256 py) = _priceLegs(id);
        assertEq(px, xR0, "the pool is priced at the pair it held before the removal");
        assertEq(py, yF0, "on both legs");

        vm.warp(block.timestamp + 7 days);
        uint160 band = VpammReads.sqrtPriceX96(meta.currency(id).vpammKey);
        (uint256 rPooled, uint256 fPooled) = keeper.addDepth(id, ADD, band, band);

        // The slice sits on the stored price: the fiat leg is the least that carries the redemption leg's share.
        (, uint256 fAtPrice) = vpAMMMath.depositSlice(xR0, yF0, rPooled, 1e40);
        assertEq(fPooled, fAtPrice, "the fiat leg is what the stored price asks for");
        (uint256 xA, uint256 yA) = _legs(id);
        assertEq(xA, left + rPooled, "the redemption leg landed on the dust");
        assertEq(yA, yL + fPooled, "and the fiat leg");
        (px, py) = _priceLegs(id);
        assertEq(px, xA, "both legs are over the dust size, so the pool prices on its reserves again");
        assertEq(py, yA, "on both legs");
        assertApproxEqRel(
            vpAMMMath.rhoOf(xA, yA), vpAMMMath.rhoOf(xR0, yF0), 1e6, "and the price is the one it held, to 1e-12"
        );
    }

    /// @notice A pool left with one leg of dust and the other not is refilled at the price it held, not at the
    /// live ratio of its dust
    function test_addDepth_refillsAnOneLegDustPoolAtTheStoredPrice() public {
        _refillAfterLeaving(5e11);
    }

    /// @notice A pool left with both legs of dust is refilled at the price it held
    function test_addDepth_refillsABothLegsDustPoolAtTheStoredPrice() public {
        _refillAfterLeaving(5);
    }
}
