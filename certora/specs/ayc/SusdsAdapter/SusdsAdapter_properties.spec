// sUSDS adapter: withdraw limit, capped value, quote floor and cap, deposit refusals, every adapter's rules. Own file: its own PSM3 model.

import "setup/SusdsAdapter_base.spec";
import "SusdsAdapter_valid_state.spec";
import "../BaseAYCAdapter/BaseAYCAdapter_properties.spec";
import "setup/SusdsAdapter_solo.spec";
import "setup/SusdsAdapter_properties_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterNeighbours();
}


// The family rules re-proved on this instance: each carries this scene's own id, the declaring rule's
// category and number under this scene's code.

// SA-VT-01: only a deposit raises the adapter's cost basis.
use rule vtAyBasisRisesOnlyThroughDeposit;
// SA-VT-02: only a withdrawal lowers the adapter's cost basis.
use rule vtAyBasisFallsOnlyThroughWithdrawExact;
// SA-HL-01: the adapter never values its position above its cost basis plus the gain its admission allows.
use rule hlAyValuationNeverExceedsTheGainCeiling;
// SA-HL-02: a deposit leaves the adapter holding exactly the USDC it held before.
use rule hlAyDepositLeavesTheAdaptersUsdcUnchanged;
// SA-HL-03: a withdrawal paid to another account leaves the adapter's USDC unchanged.
use rule hlAyWithdrawalLeavesTheAdaptersUsdcUnchanged;
// SA-UT-01: a deposit raises the adapter's cost basis by exactly the amount deposited.
use rule utAyDepositRaisesTheBasisByItsAmount;
// SA-UT-02: a withdrawal scales the cost basis by the share of the capped valuation it leaves.
use rule utAyWithdrawalCutsTheBasisToTheShareOfValueLeft;
// SA-UT-03: a deposit pulls exactly the amount deposited from the protocol.
use rule utAyDepositPullsExactlyItsAmountFromTheCore;
// SA-UT-04: a deposit moves exactly its amount to the venue's USDC holder.
use rule utAyDepositMovesItsAmountIntoTheVenue;
// SA-UT-05: a withdrawal delivers exactly the amount asked to the receiver it names.
use rule utAyWithdrawalDeliversExactlyItsAmountToTheReceiver;
// SA-UT-06: a withdrawal reports as consumed the fall in capped valuation, or zero for a zero withdrawal.
use rule utAyWithdrawalReportsTheFallOfItsValuationAsConsumed;
// SA-UT-07: a deposit moves the USDC of no account but the protocol and the venue's USDC holder.
use rule utAyDepositMovesNoOtherAccountsUsdc;
// SA-UT-08: a withdrawal moves the USDC of no account but the receiver and the venue's USDC holder.
use rule utAyWithdrawalMovesNoOtherAccountsUsdc;
// SA-UT-09: the adapter reports that it settles every withdrawal in the calling transaction.
use rule utAyVenueReportsItSettlesSynchronously;
// SA-RC-02: the protocol can withdraw part of the position and keep part of its cost basis.
use rule rcAyTheCoreCanWithdrawPartOfThePosition;
// SA-RC-03: the protocol can clear a nonzero cost basis with a withdrawal.
use rule rcAyTheCoreCanEmptyThePosition;
// SA-RC-04: the protocol can withdraw from a position valued at its full gain ceiling.
use rule rcAyTheCoreCanWithdrawFromAVenueValuedAtItsGainCeiling;
// SA-RV-01: the adapter refuses a nonzero withdrawal paid to the venue's USDC holder.
use rule rvAyWithdrawExactRefusesAPaymentToTheVenuesOwnHolder;
// SA-AC-01: no caller but the protocol completes any of the adapter's money-moving functions.
use rule acAyNoCallerButTheCoreGetsThroughADoor;

// --- unit_tests ---

// AY-UT-13: SusdsAdapter reports as withdrawable now exactly the USDC PSM3 holds at its pocket.
rule utAySusdsReportsThePocketsUsdcAsWithdrawable(env e) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    mathint pocketHeld = ghostERC20Balances128[usdc][ghostPSM3Pocket];

    uint256 withdrawable = _SusdsAdapter.withdrawableNow(e);

    assert(to_mathint(withdrawable) == pocketHeld, "the adapter passes on the USDC PSM3 can pay out now");
}

// AY-UT-14: SusdsAdapter values sUSDS at PSM3's USDC swap preview, capped at the gain ceiling, zero if no basis.
rule utAySusdsPositionIsValuedAtItsPreviewCappedAtTheCeiling(env e) {
    setupBaseAYCAdapterValidState(e);

    mathint held = ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter];
    mathint gross = held == 0 ? 0
        : to_mathint(ghostPSM3QuoteExactIn[SUSDS_AY_CVL()][USDC_AY_CVL()][assert_uint256(held)][e.block.timestamp]);
    mathint ceiling = AY_GAIN_CEILING();
    mathint expected = gross == 0 || ghostAyPrincipal256 == 0 ? 0 : (gross < ceiling ? gross : ceiling);

    uint256 value = _SusdsAdapter.valuationInUSDC(e);

    assert(to_mathint(value) == expected, "the position is worth its PSM3 preview, capped");
}

// AY-UT-15: SusdsAdapter asks PSM3, as the least sUSDS a deposit accepts, for par less its premium bound.
rule utAyDepositThroughPsm3AsksForParLessThePremiumBound(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    mathint premium = _SusdsAdapter.getMaxPremiumBps();
    mathint floorOut = usdcIn * USDC_TO_SUSDS_AY_CVL() * BPS_AY_CVL() / (BPS_AY_CVL() + premium);

    _SusdsAdapter.deposit(e, usdcIn);

    assert(to_mathint(ghostPSM3LastMinAmountOut) == floorOut, "a deposit's floor is par less the premium bound");
}

// AY-UT-16: SusdsAdapter caps the sUSDS PSM3 may take for a withdrawal at par.
rule utAyWithdrawalThroughPsm3SpendsAtMostPar(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    _SusdsAdapter.withdrawExact(e, usdcOut, to);

    assert(to_mathint(ghostPSM3LastMaxAmountIn) == usdcOut * USDC_TO_SUSDS_AY_CVL(),
        "a withdrawal pays no more than par in sUSDS");
}

// --- reverts ---

// AY-RV-03: only a stranger, an overflow, no USDC or a low or unpaid quote fails a funded SusdsAdapter deposit.
rule rvAyDepositThroughPsm3FailsOnlyOnTheCallerAnOverflowNothingOrTheQuote(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    mathint payerAllowance = ghostERC20Allowances256[usdc][e.msg.sender][_SusdsAdapter];
    require(ghostERC20Balances128[usdc][e.msg.sender] >= to_mathint(usdcIn)
        && (payerAllowance == max_uint256 || payerAllowance >= to_mathint(usdcIn)),
        "SCOPE: a caller holding and approving the amount, as the core does before it deposits");

    mathint premium = _SusdsAdapter.getMaxPremiumBps();
    mathint floorOut = usdcIn * USDC_TO_SUSDS_AY_CVL() * BPS_AY_CVL() / (BPS_AY_CVL() + premium);
    mathint quote = ghostPSM3QuoteExactIn[USDC_AY_CVL()][SUSDS_AY_CVL()][usdcIn][e.block.timestamp];
    bool callerNotCore = e.msg.sender != _SusdsAdapter.metaVifi();
    bool basisOverflows = ghostAyPrincipal256 + usdcIn > max_uint256;
    bool nothingIn = usdcIn == 0;
    bool quoteUnderFloor = quote < floorOut;
    bool psm3Short = ghostERC20Balances128[SUSDS_AY_CVL()][PSM3_AY_CVL()] < quote;

    _SusdsAdapter.deposit@withrevert(e, usdcIn);
    bool reverted = lastReverted;

    assert(reverted => (callerNotCore || basisOverflows || nothingIn || quoteUnderFloor || psm3Short),
        "fails only for a stranger, overflow, nothing, a low or unpaid quote");
}
