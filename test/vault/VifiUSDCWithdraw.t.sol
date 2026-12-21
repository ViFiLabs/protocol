// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VifiUSDCFixture} from "test/vault/VifiUSDCFixture.sol";
import {Errors} from "src/utils/Errors.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Claiming by assets: `withdraw` prices the claim in shares from the epoch's own ratio, rounds the shares
/// against the claimant and refuses a claim past what the epoch has funded
contract VifiUSDCWithdrawTest is VifiUSDCFixture {
    /// @dev A share price above one and an exit fee that does not divide, so the epoch's shares per asset unit are
    /// not a whole number
    uint256 internal constant SEED_BOOK = 333e6;
    uint16 internal constant EXIT_FEE_BPS = 77;
    uint256 internal constant DEPOSIT = 1_000 * ONE_USDC;

    uint256 internal requestedShares;
    uint256 internal obligation;

    /// @dev Alice deposits, the book is seeded above the float, and half her shares plus an odd remainder are
    /// requested, struck and funded in epoch 1
    function _fundedEpoch(uint256 request) internal {
        _deposit(alice, DEPOSIT);
        metaVifi.seedBook(SEED_BOOK);
        vault.setFees(0, EXIT_FEE_BPS, 0, 0);
        _request(alice, request);
        _fulfilNext();
        (,, uint256 shares,, uint256 owed, uint256 paid) = _epochView(1);
        requestedShares = shares;
        obligation = owed;
        assertEq(paid, owed, "the epoch is funded in full");
    }

    function _sharesFor(uint256 assets) internal view returns (uint256) {
        return Math.mulDiv(assets, requestedShares, obligation, Math.Rounding.Ceil);
    }

    /// @dev A claim of assets burns the shares rounded up, and the epoch's remaining claim falls by exactly those
    /// Killed by: rounding the claim's shares down, which burns one share less than the ratio asks
    function test_withdraw_burnsTheSharesRoundedUpAgainstTheClaimant() public {
        _fundedEpoch(444_444_444_444_444_447_777);
        uint256 assets = 123_457;
        uint256 shares = _sharesFor(assets);
        assertGt(shares, Math.mulDiv(assets, requestedShares, obligation), "not vacuous: the ratio does not divide");
        uint256 claimBefore = vault.claimableRedeemRequest(1, alice);

        vm.expectEmit(true, true, true, true, address(vault));
        emit IERC4626.Withdraw(alice, bob, alice, assets, shares);
        vm.prank(alice);
        vault.withdraw(assets, bob, alice);

        assertEq(
            vault.claimableRedeemRequest(1, alice), claimBefore - shares, "the claim falls by the rounded-up shares"
        );
        assertEq(
            usdc.balanceOf(bob), 1_000_000 * ONE_USDC + assets, "and the receiver is paid exactly the assets asked"
        );
    }

    /// @dev The whole claim in assets is claimable, and one raw unit more is refused with the shares it would burn
    /// and the shares that are claimable
    function test_withdraw_revertsOneUnitBeyondTheClaimable() public {
        _fundedEpoch(444_444_444_444_444_447_777);
        uint256 maxAssets = vault.maxWithdraw(alice);
        uint256 available = vault.claimableRedeemRequest(1, alice);
        assertGt(maxAssets, 0, "not vacuous: there is a claim");

        uint256 tooMany = _sharesFor(maxAssets + 1);
        assertGt(tooMany, available, "not vacuous: one unit more needs more shares than are claimable");
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__ExceedsClaimable.selector, tooMany, available));
        vault.withdraw(maxAssets + 1, alice, alice);
        assertEq(vault.claimableRedeemRequest(1, alice), available, "a refused claim moves nothing");

        vm.prank(alice);
        vault.withdraw(maxAssets, alice, alice);
        assertLe(
            vault.claimableRedeemRequest(1, alice), 1e12, "the whole claim in assets leaves under a raw unit of shares"
        );
    }

    /// @dev At a share price of one and no fee the ratio is exact, so the whole claim in assets burns exactly the
    /// claimable shares: the claim lands on the limit and is paid
    /// Killed by: refusing a claim that equals the claimable shares
    function test_withdraw_aClaimOnTheExactLimitIsPaid() public {
        _deposit(alice, DEPOSIT);
        _request(alice, 400e18);
        _fulfilNext();
        (,, uint256 shares,, uint256 owed,) = _epochView(1);
        requestedShares = shares;
        obligation = owed;
        uint256 available = vault.claimableRedeemRequest(1, alice);
        assertEq(
            _sharesFor(owed), available, "not vacuous: the whole claim in assets needs exactly the claimable shares"
        );

        vm.prank(alice);
        assertEq(vault.withdraw(owed, alice, alice), available, "the claim at the limit is paid");
        assertEq(vault.claimableRedeemRequest(1, alice), 0, "and nothing is left");
    }

    /// @dev With the epoch funded only in part, the claim is the funded share of the request: asking for more than
    /// that refuses even though the obligation is larger
    function test_withdraw_aPartlyFundedEpochRefusesWhatIsStillUnfunded() public {
        _deposit(alice, DEPOSIT);
        metaVifi.seedBook(SEED_BOOK);
        vault.setFees(0, EXIT_FEE_BPS, 0, 0);
        _request(alice, 444_444_444_444_444_447_777);
        metaVifi.setDeliverableCap(metaVifi.aU() / 4, true);
        _fulfilNext();
        (,, uint256 shares,, uint256 owed, uint256 paid) = _epochView(1);
        requestedShares = shares;
        obligation = owed;
        assertLt(paid, owed, "not vacuous: the epoch is funded in part");

        uint256 available = vault.claimableRedeemRequest(1, alice);
        uint256 maxAssets = vault.maxWithdraw(alice);
        assertGt(maxAssets, 0, "and part of it is claimable");
        assertLt(maxAssets, owed, "though not all of it");

        uint256 asked = maxAssets + 2;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__ExceedsClaimable.selector, _sharesFor(asked), available));
        vault.withdraw(asked, alice, alice);

        vm.prank(alice);
        vault.withdraw(maxAssets, alice, alice);
    }

    /// @dev Claiming in three pieces by assets: each piece burns shares rounded up against the claimant, the pieces
    /// never pay the epoch past its obligation, and the shares burned across them are at least what one claim of the
    /// same total asks. The rest is redeemed by shares and the epoch still pays no more than it owes
    function test_fuzz_withdraw_piecesBurnAtLeastTheSharesOfOneClaimAndNeverOverpay(
        uint256 request,
        uint256 feeBps,
        uint256 seed,
        uint256 cutOne,
        uint256 cutTwo
    ) public {
        _deposit(alice, DEPOSIT);
        metaVifi.seedBook(bound(seed, 1e6, 900e6));
        vault.setFees(0, uint16(bound(feeBps, 0, 100)), 0, 0);
        request = bound(request, 10e18, vault.balanceOf(alice) / 2);
        _request(alice, request);
        _fulfilNext();
        (,, uint256 shares,, uint256 owed, uint256 paid) = _epochView(1);
        requestedShares = shares;
        obligation = owed;
        assertEq(paid, owed, "the epoch is funded in full");

        uint256 paidOut;
        uint256 burned;
        uint256[2] memory cuts = [bound(cutOne, 1, 1e4), bound(cutTwo, 1, 1e4)];
        for (uint256 i = 0; i < cuts.length; i++) {
            uint256 assets = Math.mulDiv(vault.maxWithdraw(alice), cuts[i], 1e4 + 1);
            if (assets == 0) continue;
            uint256 claimBefore = vault.claimableRedeemRequest(1, alice);
            vm.prank(alice);
            vault.withdraw(assets, alice, alice);
            uint256 took = claimBefore - vault.claimableRedeemRequest(1, alice);
            assertEq(took, _sharesFor(assets), "the shares burned are the rounded-up share of the claim");
            assertGe(
                took * obligation, assets * requestedShares, "the claimant never burns less than the claim is worth"
            );
            paidOut += assets;
            burned += took;
        }
        assertGe(burned, _sharesFor(paidOut), "pieces burn at least what one claim of the total burns");

        uint256 rest = vault.maxRedeem(alice);
        if (rest != 0) {
            vm.prank(alice);
            paidOut += vault.redeem(rest, alice, alice);
        }
        assertLe(paidOut, obligation, "the epoch pays out no more than its obligation");
    }
}
