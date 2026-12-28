// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {PULL_ROUNDINGS_PER_CURRENCY} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice A raise that reaches the forced close after the vpAMM of a currency was pulled to its full
/// capacity, through the real core. The first currency has all of its circulating fiat back in the core, so
/// the pull can take its whole redemption reserve; the second stays live with fiat in circulation.
/// @dev With one currency only, the state this needs is out of reach: once every fiat token is back in the core
/// the exit-value equity is the whole book, so a loss past the equity cannot exist, and the loss that the pool
/// cannot raise but the equity covers is one wei wide, inside the rounding allowance, so no record opens
contract vpAMMForcedCloseTest is ForcedTerminationFixture {
    // A loss past the exit-value equity, USDC (6 decimals): it makes the close due at once
    uint256 internal constant PAST_THE_EQUITY = 1_000e6;
    // A loss past what the pools can raise and inside the equity, USDC (6 decimals)
    uint256 internal constant PAST_THE_CAPACITY = 1_000e6;

    // The price a pool keeps through a pull, as a relative error (WAD): 1e-12, the dust pools' bound
    uint256 internal constant PRICE_TOLERANCE = 1e6;

    bytes32 internal second;

    function setUp() public override {
        super.setUp();
        fundUSDC(lp, PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), PROVISION);
        vault.deposit(PROVISION, lp);
        vm.stopPrank();
        id = _open("NGN");
        second = _open("NGN2");
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        _drain(id);
    }

    /// @dev The Issuer takes its genesis book out and every fiat token of `cid` goes back to the core
    function _drain(bytes32 cid) internal {
        DataTypes.Currency memory c = meta.currency(cid);
        _exitGenesisBook(meta, cid);
        uint256 held = c.ft.balanceOf(issuer);
        TestSwapper seller = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vm.prank(issuer);
        c.ft.transfer(address(seller), held);
        seller.contraction(cid, held, address(seller));
    }

    /// @dev What the ledger stages of the loss can absorb, summed over the live currencies, USDC (6 decimals)
    function _vaultClaimAll() internal view returns (uint256 claim) {
        claim = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            claim += c.hU + c.qU + _cU(meta, ids[i]);
        }
    }

    function _legs(bytes32 cid) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(cid);
        return VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
    }

    function _priceLegs(bytes32 cid) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(cid);
        return VpammReads.priceReserves(c.vpammKey, c.ftIsCurrency0);
    }

    struct Stored {
        uint256 rho;
    }

    function _stored(bytes32 cid) internal view returns (Stored memory s) {
        s.rho = lens.rho(cid);
    }

    /// @dev What a closed currency leaves behind: the pool empty, its stored price and every reader intact
    function _assertClosedOnTheStoredPrice(bytes32 cid, Stored memory before_) internal view {
        assertTrue(meta.currency(cid).terminated, "the currency is closed");
        (uint256 xE, uint256 yE) = _legs(cid);
        assertEq(xE + yE, 0, "the close pulled the rest of the pool");
        (uint256 pxE, uint256 pyE) = _priceLegs(cid);
        assertGt(pxE, 0, "a stored price remains, redemption leg");
        assertGt(pyE, 0, "and fiat leg");
        assertApproxEqRel(
            lens.rho(cid), before_.rho, PRICE_TOLERANCE, "the lens reads the stored price after the close"
        );
    }

    /// @notice A raise pulls the first pool to its full capacity and leaves the rest of the loss pending; once the
    /// window has lapsed the next raise closes the currency. Both raises complete, the close reads the stored
    /// price, and no pending-loss record stays open past the rounding allowance
    function test_realizeForLoss_closesAfterAFullCapacityPullAndALapsedWindow() public {
        Stored memory first = _stored(id);
        Stored memory other = _stored(second);
        (uint256 xR0,) = _legs(id);
        assertGt(xR0, 0, "the first pool holds depth to pull");
        uint256 capacity = lens.liquidCapacity(id);
        assertGt(capacity, 0, "and has capacity");

        uint256 residual = _vaultClaimAll() + lens.liquidCapacityTotal() + PAST_THE_CAPACITY;
        assertLt(residual, _lossCeiling(), "the equity covers the loss, so the first raise closes nothing");
        _impair(residual);

        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();
        assertGe(realized, capacity, "the raise took at least the first pool's capacity");
        assertEq(lens.liquidCapacity(id), 0, "the first pool is at its full capacity pull");
        assertFalse(meta.currency(id).terminated, "nothing closes yet");
        assertGt(unmet, PULL_ROUNDINGS_PER_CURRENCY * ids.length, "the rest of the loss is pending");
        assertGt(meta.pendingLossSince(), 0, "a pending-loss record is open");
        assertApproxEqRel(
            lens.rho(id), first.rho, PRICE_TOLERANCE, "the lens reads the stored price on the pulled pool"
        );

        vm.warp(block.timestamp + PENDING_LOSS_WINDOW + 1);
        (, unmet) = keeper.realizeForLoss();

        assertTrue(meta.currency(id).terminated, "the lapsed window closes the first currency");
        _assertClosedOnTheStoredPrice(id, first);
        if (meta.currency(second).terminated) _assertClosedOnTheStoredPrice(second, other);
        assertLe(unmet, PULL_ROUNDINGS_PER_CURRENCY * ids.length, "no more than the rounding allowance is unplaced");
        assertEq(meta.pendingLossSince(), 0, "so no pending-loss record stays open");
        meta.navL();
        meta.nav();
    }

    /// @notice One raise on a loss past the equity pulls the full capacity and closes the first currency in the
    /// same call
    function test_realizeForLoss_aLossPastTheEquityPullsTheFullCapacityAndCloses() public {
        Stored memory first = _stored(id);
        Stored memory other = _stored(second);

        _impair(_lossCeiling() + PAST_THE_EQUITY);
        (, uint256 unmet) = keeper.realizeForLoss();

        assertTrue(meta.currency(id).terminated, "the loss past the equity closes the first currency");
        _assertClosedOnTheStoredPrice(id, first);
        if (meta.currency(second).terminated) _assertClosedOnTheStoredPrice(second, other);
        assertLe(unmet, PULL_ROUNDINGS_PER_CURRENCY * ids.length, "no more than the rounding allowance is unplaced");
        assertEq(meta.pendingLossSince(), 0, "so no pending-loss record opens");
        meta.navL();
        meta.nav();
    }
}
