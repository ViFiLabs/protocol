// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VifiUSDCFixture} from "test/vault/VifiUSDCFixture.sol";
import {USDC_TO_WAD} from "src/vault/VifiUSDCStorage.sol";

/// @notice A struck epoch that the float cannot pay leaves the vault with no shares while the core is live. These
/// tests pin the bound of each part of that accepted state over the states a holder can reach: no claim is lost and
/// the wait ends when float arrives, equity booked at zero supply stays with the virtual shares, and a later venue
/// loss falls on the unpaid obligation alone, with no junior cushion in front of it
contract VifiUSDCZeroSupplyBoundTest is VifiUSDCFixture {
    // The largest book the fuzz builds, USDC (6 decimals): one hundred million
    uint256 internal constant MAX_DEPOSIT = 100_000_000e6;
    // The largest equity booked at zero supply, USDC (6 decimals): one million
    uint256 internal constant MAX_EQUITY = 1_000_000e6;
    // The exit fee ceiling, bps
    uint256 internal constant MAX_EXIT_FEE_BPS = 100;
    uint256 internal constant BPS = 10_000;
    // The most a rounding step moves a USDC amount, raw units
    uint256 internal constant ROUNDING = 1;

    struct Strike {
        uint256 deposit;
        uint256 float;
        uint256 obligation;
        uint256 paid;
    }

    /// @dev Alice holds the whole supply, `float` of her deposit stays as float and the rest sits in the book, then she
    /// queues every share and the epoch is struck
    function _strikeEveryShare(uint256 depositSeed, uint256 floatSeed, uint256 exitFeeSeed)
        internal
        returns (Strike memory s)
    {
        s.deposit = bound(depositSeed, 2e6, MAX_DEPOSIT);
        uint256 exitFeeBps = bound(exitFeeSeed, 0, MAX_EXIT_FEE_BPS);
        // The float stays under what the epoch will be priced for, so the epoch is short
        s.float = bound(floatSeed, 0, s.deposit * (BPS - exitFeeBps) / BPS - 2);
        vault.setFees(0, uint16(exitFeeBps), 0, 0);

        _fund(alice, s.deposit);
        _deposit(alice, s.deposit);
        metaVifi.pushToBook(s.deposit - s.float);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();

        assertEq(vault.totalSupply(), 0, "every share was queued, so the strike burned the supply");
        (,,,, s.obligation, s.paid) = vault.epochAt(1);
    }

    /// @dev What waits is what the epoch is priced for and not funded: it is the same wherever float comes from, no
    /// permissionless call frees it, and a deposit that brings float pays the claimant in full
    function test_fuzz_zeroSupplyStrike_theWaitEndsWhenFloatArrivesAndNoClaimIsLost(
        uint256 depositSeed,
        uint256 floatSeed,
        uint256 exitFeeSeed
    ) public {
        Strike memory s = _strikeEveryShare(depositSeed, floatSeed, exitFeeSeed);

        assertLe(s.paid, s.float, "only float that exists is reserved");
        assertEq(vault.fundingShortfall(), s.obligation - s.paid, "the shortfall is the priced and unfunded part");
        assertGt(vault.fundingShortfall(), 0, "a float under the obligation leaves the epoch short");

        // Time and the permissionless doors free nothing
        vm.warp(block.timestamp + 30 days);
        vault.fund();
        assertEq(vault.fundingShortfall(), s.obligation - s.paid, "no float arrived, so nothing was funded");
        assertEq(vault.totalSupply(), 0, "the supply stays at zero");

        // A deposit brings the float: the shortfall and the fee queued behind it
        uint256 incoming = vault.fundingShortfall() + vault.pendingManagerFees() + 1e6;
        _fund(bob, incoming);
        _deposit(bob, incoming);
        assertEq(vault.fundingShortfall(), 0, "float that reached the vault funded the epoch");

        uint256 received = _redeemAll(alice);
        assertEq(received, s.obligation, "the claim is paid in full at the struck price");
    }

    function _redeemAll(address who) internal returns (uint256 assets) {
        uint256 shares = vault.maxRedeem(who);
        vm.prank(who);
        assets = vault.redeem(shares, who, who);
    }

    /// @dev Equity that is booked while the supply is zero stays with the virtual shares: the next depositor owns what
    /// it paid in and none of that equity, so the whole of it is unowned NAV
    function test_fuzz_zeroSupplyEquity_theNextDepositorOwnsNoneOfIt(
        uint256 equitySeed,
        uint256 depositSeed,
        bool venueGain
    ) public {
        _fund(alice, 1_000e6);
        _deposit(alice, 1_000e6);
        _request(alice, vault.balanceOf(alice));
        _fulfilNext();
        _redeemAll(alice);
        assertEq(vault.totalSupply(), 0, "the vault has no shares");

        uint256 equity = bound(equitySeed, 1, MAX_EQUITY);
        if (venueGain) metaVifi.setUnmarkedGain(equity);
        else metaVifi.seedBook(equity);

        uint256 assets = bound(depositSeed, 1e6, MAX_DEPOSIT);
        _fund(bob, assets);
        _deposit(bob, assets);

        uint256 owned = vault.convertToAssets(vault.balanceOf(bob));
        assertLe(owned, assets, "the depositor owns no more than it paid in");
        assertGe(owned + ROUNDING, assets, "and it owns what it paid in, give or take one rounding step");
        uint256 unowned = vault.totalAssets() - owned;
        assertGe(unowned + ROUNDING, equity, "the booked equity stays with the virtual shares");
    }

    /// @dev A venue loss after the strike falls on the unpaid obligation: no shares stand in front of it, the funded part
    /// is reserved cash and absorbs none of it, and the NAV falls short of the obligation by the loss less the manager
    /// fee queued behind the obligation
    function test_fuzz_zeroSupplyStrike_aLaterLossFallsOnTheUnpaidObligationAlone(
        uint256 depositSeed,
        uint256 floatSeed,
        uint256 exitFeeSeed,
        uint256 lossSeed
    ) public {
        Strike memory s = _strikeEveryShare(depositSeed, floatSeed, exitFeeSeed);
        uint256 book = s.deposit - s.float;
        uint256 loss = bound(lossSeed, 0, book);
        uint256 fees = vault.pendingManagerFees();
        uint256 reservedBefore = metaVifi.aResU();

        metaVifi.markNav(-int256(loss));

        // The NAV is short of the obligation by the loss less the fee queued behind it
        int256 deficit = int256(s.obligation) - int256(metaVifi.nav() / USDC_TO_WAD);
        assertApproxEqAbs(deficit, int256(loss) - int256(fees), 2 * ROUNDING, "the loss lands on the obligation");

        // No junior cushion: with a loss, nothing is left for shares
        if (loss > 2 * ROUNDING) assertEq(vault.liveNav(), 0, "no equity stands in front of the obligation");
        assertEq(vault.fundingShortfall(), s.obligation - s.paid, "the wait is unchanged by the loss");

        // The funded part is cash in the float and is paid in full
        assertEq(metaVifi.aResU(), reservedBefore, "the reservation is untouched");
        if (vault.maxRedeem(alice) != 0) {
            uint256 received = _redeemAll(alice);
            assertApproxEqAbs(received, s.paid, ROUNDING, "the funded part is paid in full");
        } else {
            assertLe(s.paid, ROUNDING, "a funded part above one raw unit is always claimable");
        }
    }
}
