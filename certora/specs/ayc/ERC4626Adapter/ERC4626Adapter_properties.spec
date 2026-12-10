// ERC4626 adapter: price time, withdraw limit, capped value, deposit refusals, plus every adapter's rules. Own file: its own venue models.

import "setup/ERC4626Adapter_base.spec";
import "ERC4626Adapter_valid_state.spec";
import "../BaseAYCAdapter/BaseAYCAdapter_properties.spec";
import "setup/ERC4626Adapter_solo.spec";
import "setup/ERC4626Adapter_redeem_plain_model.spec";
import "setup/ERC4626Adapter_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterNeighbours();
}


// The family rules re-proved on this instance: each carries this scene's own id, the declaring rule's
// category and number under this scene's code.

// EA-VT-01: only a deposit raises the adapter's cost basis.
use rule vtAyBasisRisesOnlyThroughDeposit;
// EA-VT-02: only a withdrawal lowers the adapter's cost basis.
use rule vtAyBasisFallsOnlyThroughWithdrawExact;
// EA-HL-01: the adapter never values its position above its cost basis plus the gain its admission allows.
use rule hlAyValuationNeverExceedsTheGainCeiling;
// EA-HL-02: a deposit leaves the adapter holding exactly the USDC it held before.
use rule hlAyDepositLeavesTheAdaptersUsdcUnchanged;
// EA-HL-03: a withdrawal paid to another account leaves the adapter's USDC unchanged.
use rule hlAyWithdrawalLeavesTheAdaptersUsdcUnchanged;
// EA-UT-01: a deposit raises the adapter's cost basis by exactly the amount deposited.
use rule utAyDepositRaisesTheBasisByItsAmount;
// EA-UT-02: a withdrawal scales the cost basis by the share of the capped valuation it leaves.
use rule utAyWithdrawalCutsTheBasisToTheShareOfValueLeft;
// EA-UT-03: a deposit pulls exactly the amount deposited from the protocol.
use rule utAyDepositPullsExactlyItsAmountFromTheCore;
// EA-UT-04: a deposit moves exactly its amount to the venue's USDC holder.
use rule utAyDepositMovesItsAmountIntoTheVenue;
// EA-UT-05: a withdrawal delivers exactly the amount asked to the receiver it names.
use rule utAyWithdrawalDeliversExactlyItsAmountToTheReceiver;
// EA-UT-06: a withdrawal reports as consumed the fall in capped valuation, or zero for a zero withdrawal.
use rule utAyWithdrawalReportsTheFallOfItsValuationAsConsumed;
// EA-UT-07: a deposit moves the USDC of no account but the protocol and the venue's USDC holder.
use rule utAyDepositMovesNoOtherAccountsUsdc;
// EA-UT-08: a withdrawal moves the USDC of no account but the receiver and the venue's USDC holder.
use rule utAyWithdrawalMovesNoOtherAccountsUsdc;
// EA-UT-09: the adapter reports that it settles every withdrawal in the calling transaction.
use rule utAyVenueReportsItSettlesSynchronously;
// EA-RC-02: the protocol can withdraw part of the position and keep part of its cost basis.
use rule rcAyTheCoreCanWithdrawPartOfThePosition;
// EA-RC-03: the protocol can clear a nonzero cost basis with a withdrawal.
use rule rcAyTheCoreCanEmptyThePosition;
// EA-RC-04: the protocol can withdraw from a position valued at its full gain ceiling.
use rule rcAyTheCoreCanWithdrawFromAVenueValuedAtItsGainCeiling;
// EA-RV-01: the adapter refuses a nonzero withdrawal paid to the venue's USDC holder.
use rule rvAyWithdrawExactRefusesAPaymentToTheVenuesOwnHolder;
// EA-AC-01: no caller but the protocol completes any of the adapter's money-moving functions.
use rule acAyNoCallerButTheCoreGetsThroughADoor;

// --- unit_tests ---

// AY-UT-10: ERC4626Adapter always reports its price as updated at the current block.
rule utAyVaultPriceIsCurrentAtEveryBlock(env e) {
    setupBaseAYCAdapterValidState(e);

    uint256 updatedAt = _ERC4626Adapter.priceUpdatedAt(e);

    assert(to_mathint(updatedAt) == to_mathint(e.block.timestamp), "the vault's price never reads as stale");
}

// AY-UT-11: ERC4626Adapter reports as withdrawable now exactly the limit its vault sets for it.
rule utAyVaultReportsItsWithdrawLimit(env e) {
    setupBaseAYCAdapterValidState(e);

    address vault = _ERC4626Adapter.vault();
    mathint limit = ghostERC4626VenueMaxWithdraw(vault, ghostERC4626VenueState[vault], _ERC4626Adapter);

    uint256 withdrawable = _ERC4626Adapter.withdrawableNow(e);

    assert(to_mathint(withdrawable) == limit, "the adapter passes on the vault's own withdraw limit");
}

// AY-UT-12: ERC4626Adapter values shares at redemption preview, capped at the gain ceiling, zero with no basis.
rule utAyVaultPositionIsValuedAtItsPreviewCappedAtTheCeiling(env e) {
    setupBaseAYCAdapterValidState(e);

    address vault = _ERC4626Adapter.vault();
    mathint shares = ghostERC20Balances128[vault][_ERC4626Adapter];
    mathint gross = shares == 0 ? 0
        : to_mathint(ghostERC4626VenuePreviewRedeem(vault, ghostERC4626VenueState[vault], assert_uint256(shares)));
    mathint ceiling = AY_GAIN_CEILING();
    mathint expected = gross == 0 || ghostAyPrincipal256 == 0 ? 0 : (gross < ceiling ? gross : ceiling);

    uint256 value = _ERC4626Adapter.valuationInUSDC(e);

    assert(to_mathint(value) == expected, "the position is worth its share preview, capped");
}

// --- reverts ---

// AY-RV-02: only a stranger, a basis overflow or the vault's refusal fails a funded ERC4626Adapter deposit.
rule rvAyDepositIntoTheVaultFailsOnlyForAStrangerAnOverflowOrARefusingVault(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _ERC4626Adapter.usdc();
    mathint payerAllowance = ghostERC20Allowances256[usdc][e.msg.sender][_ERC4626Adapter];
    require(ghostERC20Balances128[usdc][e.msg.sender] >= to_mathint(usdcIn)
        && (payerAllowance == max_uint256 || payerAllowance >= to_mathint(usdcIn)),
        "SCOPE: a caller holding and approving the amount, as the core does before it deposits");

    address vault = _ERC4626Adapter.vault();
    bool callerNotCore = e.msg.sender != _ERC4626Adapter.metaVifi();
    bool basisOverflows = ghostAyPrincipal256 + usdcIn > max_uint256;
    bool vaultRefuses = ghostERC4626VenueRefusesDeposit(vault, ghostERC4626VenueState[vault]);

    _ERC4626Adapter.deposit@withrevert(e, usdcIn);
    bool reverted = lastReverted;

    assert(reverted => (callerNotCore || basisOverflows || vaultRefuses),
        "a funded deposit fails only for a stranger, an overflow or a refusing vault");
}
