// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VifiUSDCFixture} from "test/vault/VifiUSDCFixture.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice A core that pays a claim nothing: only a one-unit claim is discharged unpaid, any larger claim refuses
/// and moves nothing
contract VifiUSDCZeroPayTest is VifiUSDCFixture {
    /// @dev The most raw units a claim may lose to venue rounding, as the vault holds it
    uint256 internal constant MAX_FRICTION = 10;
    /// @dev Shares per raw USDC unit at the first deposit's price of one
    uint256 internal constant SHARES_PER_UNIT = 1e12;

    /// @dev Alice's claim is worth `assets` raw units, struck and fully funded in epoch 1
    function _claimOf(uint256 assets) internal returns (uint256 shares) {
        _deposit(alice, 1_000 * ONE_USDC);
        shares = assets * SHARES_PER_UNIT;
        _request(alice, shares);
        _fulfilNext();
        (,,,, uint256 owed,) = _epochView(1);
        assertEq(owed, assets, "the claim is worth the units asked");
        assertEq(vault.maxRedeem(alice), shares, "and all of it is claimable");
    }

    /// @dev A claim of two to ten units against a core that pays nothing refuses with Vault__ZeroAssets: the
    /// friction check passes for these sizes, so only the zero-pay refusal stands between the claimant and an
    /// unpaid discharge. Nothing moves on the refusal
    /// Killed by: removing the zero-pay refusal, which discharges the claim and pays nothing
    function test_redeem_aCorePayingNothingForANonDustClaimRefuses() public {
        for (uint256 assets = 2; assets <= MAX_FRICTION; assets++) {
            uint256 snap = vm.snapshotState();
            uint256 shares = _claimOf(assets);
            metaVifi.setDrawShortfall(assets);
            uint256 outstanding = vault.outstandingObligationTotal();
            uint256 balance = usdc.balanceOf(alice);

            vm.prank(alice);
            vm.expectRevert(Errors.Vault__ZeroAssets.selector);
            vault.redeem(shares, alice, alice);

            assertEq(vault.maxRedeem(alice), shares, "the claim is untouched");
            assertEq(vault.outstandingObligationTotal(), outstanding, "the obligation is untouched");
            assertEq(usdc.balanceOf(alice), balance, "and nothing was paid");
            vm.revertToState(snap);
        }
    }

    /// @dev The same through `withdraw`, which prices the claim in shares first
    function test_withdraw_aCorePayingNothingForANonDustClaimRefuses() public {
        _claimOf(5);
        metaVifi.setDrawShortfall(5);

        vm.prank(alice);
        vm.expectRevert(Errors.Vault__ZeroAssets.selector);
        vault.withdraw(5, alice, alice);

        assertEq(vault.maxWithdraw(alice), 5, "the claim is untouched");
    }

    /// @dev A one-unit claim is the dust the vault lets go: the core paying nothing for it discharges the claim
    /// and the claimant receives nothing
    function test_redeem_aOneUnitClaimIsDischargedWhenTheCorePaysNothing() public {
        uint256 shares = _claimOf(1);
        metaVifi.setDrawShortfall(1);
        uint256 balance = usdc.balanceOf(alice);

        vm.prank(alice);
        vault.redeem(shares, alice, alice);

        assertEq(usdc.balanceOf(alice), balance, "nothing was paid");
        assertEq(vault.maxRedeem(alice), 0, "and the claim is discharged");
        assertEq(vault.outstandingObligationTotal(), 0, "with the obligation");
    }

    /// @dev A partial payment inside the friction cap is a paid claim: the core pays assets less the shortfall
    function test_redeem_aPartPaymentInsideTheCapIsPaid() public {
        uint256 shares = _claimOf(5);
        metaVifi.setDrawShortfall(3);
        uint256 balance = usdc.balanceOf(alice);

        vm.prank(alice);
        vault.redeem(shares, alice, alice);

        assertEq(usdc.balanceOf(alice) - balance, 2, "the claimant receives what the core paid");
        assertEq(vault.maxRedeem(alice), 0, "and the claim is discharged");
    }

    /// @dev Above the friction cap a core that pays nothing still refuses as a zero payment: the zero-pay refusal is
    /// checked before the friction cap, so the claimant sees the cause and not the size of the shortfall
    function test_redeem_aClaimAboveTheCapPayingNothingRefusesAsAZeroPayment() public {
        uint256 shares = _claimOf(MAX_FRICTION + 1);
        metaVifi.setDrawShortfall(MAX_FRICTION + 1);

        vm.prank(alice);
        vm.expectRevert(Errors.Vault__ZeroAssets.selector);
        vault.redeem(shares, alice, alice);
    }
}
