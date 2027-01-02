// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VpammCoreFixture} from "test/utils/VpammCoreFixture.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The vpAMM through the real core when its reserves run down to dust or to nothing: what prices the
/// pool, what the core can still read and do, and how a refill lands. A currency reaches that state only once its
/// circulating fiat is back in the core, so every test starts from `_drained`
contract vpAMMDustPoolTest is VpammCoreFixture {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Helpers                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Removes all but `left` wei of redemption tokens from a drained pool, and checks the pool is then
    /// priced at the pair it held
    function _removeAllBut(bytes32 id, uint256 left) internal returns (uint256 xR0, uint256 yF0) {
        (xR0, yF0) = _legs(id);
        keeper.removeDepth(id, xR0 - left);

        (uint256 xL, uint256 yL) = _legs(id);
        assertEq(xL, left, "the pool is left with the dust");
        assertTrue(yL * xR0 != xL * yF0, "its live ratio is not the pool's price");
        (uint256 px, uint256 py) = _priceLegs(id);
        assertEq(px, xR0, "the pool is priced at the pair it held before the removal");
        assertEq(py, yF0, "on both legs");
    }

    /// @dev Reads everything the core and the lens read of a pool's price, so any divide by an empty reserve
    /// reverts here
    function _readEverything(bytes32 id) internal view {
        lens.rho(id);
        lens.pR(id);
        lens.dMark(id);
        lens.liquidCapacity(id);
        lens.otcDesk(id);
        meta.navL();
        meta.nav();
        meta.navLP(id);
        meta.residualDepth(id);
        VpammReads.sqrtPriceX96(meta.currency(id).vpammKey);
    }

    /// @dev Adds depth through the keeper inside a band that holds only the stored price, and checks the slice
    function _refill(bytes32 id, uint256 left, uint256 xR0, uint256 yF0) internal {
        (, uint256 yL) = _legs(id);
        vm.warp(block.timestamp + 7 days);
        uint160 band = VpammReads.sqrtPriceX96(meta.currency(id).vpammKey);
        (uint256 rPooled, uint256 fPooled) = keeper.addDepth(id, ADD, band, band);

        // The slice sits on the stored price: the fiat leg is the least that carries the redemption leg's share.
        (, uint256 fAtPrice) = vpAMMMath.depositSlice(xR0, yF0, rPooled, 1e40);
        assertEq(fPooled, fAtPrice, "the fiat leg is what the stored price asks for");
        (uint256 xA, uint256 yA) = _legs(id);
        assertEq(xA, left + rPooled, "the redemption leg landed on the dust");
        assertEq(yA, yL + fPooled, "and the fiat leg");
        (uint256 px, uint256 py) = _priceLegs(id);
        assertEq(px, xA, "both legs are over the dust size, so the pool prices on its reserves again");
        assertEq(py, yA, "on both legs");
        assertApproxEqRel(
            vpAMMMath.rhoOf(xA, yA), vpAMMMath.rhoOf(xR0, yF0), 1e6, "and the price is the one it held, to 1e-12"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Refilling a dust pool                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A pool left with one leg of dust and the other not is refilled at the price it held, not at the
    /// live ratio of its dust
    function test_addDepth_refillsAnOneLegDustPoolAtTheStoredPrice() public {
        bytes32 id = _drained();
        (uint256 xR0, uint256 yF0) = _removeAllBut(id, 5e11);
        _refill(id, 5e11, xR0, yF0);
    }

    /// @notice A pool left with both legs of dust is refilled at the price it held
    function test_addDepth_refillsABothLegsDustPoolAtTheStoredPrice() public {
        bytes32 id = _drained();
        (uint256 xR0, uint256 yF0) = _removeAllBut(id, 5);
        _refill(id, 5, xR0, yF0);
    }

    /// @notice The least the core can leave, one wei of redemption tokens, is refilled at the price the pool held
    function test_addDepth_refillsAPoolLeftWithOneWeiAtTheStoredPrice() public {
        bytes32 id = _drained();
        (uint256 xR0, uint256 yF0) = _removeAllBut(id, 1);
        _refill(id, 1, xR0, yF0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Readers on dust                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _readersAfterLeaving(uint256 left) internal {
        bytes32 id = _drained();
        uint256 rhoBefore = lens.rho(id);
        _readEverything(id);
        _removeAllBut(id, left);

        assertEq(lens.rho(id), rhoBefore, "the lens reads the price the pool held");
        _readEverything(id);
    }

    /// @notice A pool left with one leg of dust still has the price it held, and every reader reads it: a
    /// divide by a dust or empty reserve would revert here
    function test_readers_seeThePriceOfAnOneLegDustPool() public {
        _readersAfterLeaving(5e11);
    }

    function test_readers_seeThePriceOfABothLegsDustPool() public {
        _readersAfterLeaving(5);
    }

    function test_readers_seeThePriceOfAPoolLeftWithOneWei() public {
        _readersAfterLeaving(1);
    }

    /// @notice Under one raw unit of redemption tokens there is nothing for the headroom cap to keep: anyone moves
    /// the whole escrow to the hub, and the next call reports a reserve ratio with no upper value
    function test_convertExcessHeadroom_movesTheWholeEscrowOfADustSupplyAndThenRefuses() public {
        bytes32 id = _drained();
        _removeAllBut(id, 1);
        DataTypes.Currency memory before = meta.currency(id);
        assertLt(before.rt.totalSupply(), 1e12, "not vacuous: under one raw unit");
        assertGt(before.sU, 0, "not vacuous: the escrow still holds dollars");

        vm.prank(makeAddr("anyone"));
        uint256 moved = meta.convertExcessHeadroom(id);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(moved, before.sU, "the whole escrow");
        assertEq(c.sU, 0, "leaves nothing behind");
        assertEq(c.hU, before.hU + moved, "and lands in the hub");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__HeadroomWithinCap.selector, type(uint256).max, RR_MAX));
        meta.convertExcessHeadroom(id);
    }

    /// @notice Closing a currency pulls its whole pool: the pool is then empty, and the lens and the core still
    /// read the price the pool held
    function test_terminate_emptiesThePoolAndEveryReaderStillReadsItsPrice() public {
        bytes32 id = _drained();
        uint256 rhoBefore = lens.rho(id);
        (uint256 xR0, uint256 yF0) = _legs(id);
        meta.exposed_terminateReadingNav(id);

        (uint256 xL, uint256 yL) = _legs(id);
        assertEq(xL + yL, 0, "the pool is empty");
        (uint256 px, uint256 py) = _priceLegs(id);
        assertEq(px, xR0, "it is priced at the pair it held before the pull");
        assertEq(py, yF0, "on both legs");
        assertEq(lens.rho(id), rhoBefore, "the lens reads that price");
        meta.nav();
        meta.navL();
    }

    /// @notice The same close from a pool already left with dust: the pair stored first keeps pricing it
    function test_terminate_ofADustPoolKeepsTheFirstStoredPrice() public {
        bytes32 id = _drained();
        uint256 rhoBefore = lens.rho(id);
        (uint256 xR0, uint256 yF0) = _removeAllBut(id, 5);
        meta.exposed_terminateReadingNav(id);

        (uint256 xL, uint256 yL) = _legs(id);
        assertEq(xL + yL, 0, "the pool is empty");
        (uint256 px, uint256 py) = _priceLegs(id);
        assertEq(px, xR0, "the pair stored first still prices the pool");
        assertEq(py, yF0, "on both legs");
        assertEq(lens.rho(id), rhoBefore, "and the lens reads it");
    }
}
