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
// SA-HL-01: ⭐ the adapter never values its position above its cost basis plus its allowed gain.
use rule hlAyValuationNeverExceedsTheGainCeiling;
// SA-HL-02: a deposit leaves the adapter holding exactly the USDC it held before.
use rule hlAyDepositLeavesTheAdaptersUsdcUnchanged;
// SA-HL-03: a withdrawal paid to another account leaves the adapter's USDC unchanged.
use rule hlAyWithdrawalLeavesTheAdaptersUsdcUnchanged;
// SA-HL-04: a deposit raises the adapter's cost basis by exactly the amount deposited.
use rule hlAyDepositRaisesTheBasisByItsAmount;
// SA-HL-05: a withdrawal scales the cost basis by the share of the capped valuation it leaves.
use rule hlAyWithdrawalCutsTheBasisToTheShareOfValueLeft;
// SA-HL-06: a deposit pulls exactly the amount deposited from the protocol.
use rule hlAyDepositPullsExactlyItsAmountFromTheCore;
// SA-HL-07: a deposit moves exactly its amount to the venue's USDC holder.
use rule hlAyDepositMovesItsAmountIntoTheVenue;
// SA-HL-08: a withdrawal delivers exactly the amount asked to the receiver it names.
use rule hlAyWithdrawalDeliversExactlyItsAmountToTheReceiver;
// SA-HL-09: a withdrawal reports as consumed the capped valuation's fall, or zero for a zero withdrawal.
use rule hlAyWithdrawalReportsTheFallOfItsValuationAsConsumed;
// SA-HL-10: a deposit moves no account's USDC but the protocol's and the venue's USDC holder's.
use rule hlAyDepositMovesNoOtherAccountsUsdc;
// SA-HL-11: a withdrawal moves no account's USDC but the receiver's and the venue's USDC holder's.
use rule hlAyWithdrawalMovesNoOtherAccountsUsdc;
// SA-HL-12: the adapter reports that it settles every withdrawal in the calling transaction.
use rule hlAyVenueReportsItSettlesSynchronously;
// SA-RC-02: the protocol can withdraw part of the position and keep part of its cost basis.
use rule rcAyTheCoreCanWithdrawPartOfThePosition;
// SA-RC-03: the protocol can clear a nonzero cost basis with a withdrawal.
use rule rcAyTheCoreCanEmptyThePosition;
// SA-RC-04: the protocol can withdraw from a position valued at its full gain ceiling.
use rule rcAyTheCoreCanWithdrawFromAVenueValuedAtItsGainCeiling;
// SA-RV-01: the adapter refuses a nonzero withdrawal paid to the venue's USDC holder.
use rule rvAyWithdrawExactRefusesAPaymentToTheVenuesOwnHolder;
// SA-AC-01: ⭐ no caller but the protocol completes any of the adapter's money-moving functions.
use rule acAyNoCallerButTheCoreGetsThroughADoor;

// --- high_level ---

// AY-HL-16: SusdsAdapter reports as withdrawable now exactly the USDC PSM3 holds at its pocket.
rule hlAySusdsReportsThePocketsUsdcAsWithdrawable(env e) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    mathint pocketHeld = ghostERC20Balances128[usdc][ghostPSM3Pocket];

    uint256 withdrawable = _SusdsAdapter.withdrawableNow(e);

    assert(to_mathint(withdrawable) == pocketHeld, "the adapter passes on the USDC PSM3 can pay out now");
}

// AY-HL-17: SusdsAdapter values sUSDS at PSM3's preview, capped at the gain ceiling, zero with no basis.
rule hlAySusdsPositionIsValuedAtItsPreviewCappedAtTheCeiling(env e) {
    setupBaseAYCAdapterValidState(e);

    mathint held = ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter];
    mathint gross = held == 0 ? 0
        : to_mathint(ghostPSM3QuoteExactIn[SUSDS_AY_CVL()][USDC_AY_CVL()][assert_uint256(held)][e.block.timestamp]);
    mathint ceiling = AY_GAIN_CEILING();
    mathint expected = gross == 0 || ghostAyPrincipal256 == 0 ? 0 : (gross < ceiling ? gross : ceiling);

    uint256 value = _SusdsAdapter.valuationInUSDC(e);

    assert(to_mathint(value) == expected, "the position is worth its PSM3 preview, capped");
}

// AY-HL-18: SusdsAdapter asks PSM3 for at least par less its premium bound on a deposit.
rule hlAyDepositThroughPsm3AsksForParLessThePremiumBound(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    mathint premium = _SusdsAdapter.getMaxPremiumBps();
    mathint floorOut = usdcIn * USDC_TO_SUSDS_AY_CVL() * BPS_AY_CVL() / (BPS_AY_CVL() + premium);

    _SusdsAdapter.deposit(e, usdcIn);

    assert(to_mathint(ghostPSM3LastMinAmountOut) == floorOut, "a deposit's floor is par less the premium bound");
}

// AY-HL-19: SusdsAdapter caps the sUSDS PSM3 may take for a withdrawal at par.
rule hlAyWithdrawalThroughPsm3SpendsAtMostPar(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    _SusdsAdapter.withdrawExact(e, usdcOut, to);

    assert(to_mathint(ghostPSM3LastMaxAmountIn) == usdcOut * USDC_TO_SUSDS_AY_CVL(),
        "a withdrawal pays no more than par in sUSDS");
}

// --- reverts ---

// AY-RV-03b: a funded SusdsAdapter deposit of no USDC is refused.
rule rvAyDepositThroughPsm3RefusesNothing(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    mathint payerAllowance = ghostERC20Allowances256[usdc][e.msg.sender][_SusdsAdapter];
    require(ghostERC20Balances128[usdc][e.msg.sender] >= to_mathint(usdcIn)
        && (payerAllowance == max_uint256 || payerAllowance >= to_mathint(usdcIn)),
        "SCOPE: a caller holding and approving the amount, as the core does before it deposits");

    bool nothingIn = usdcIn == 0;

    _SusdsAdapter.deposit@withrevert(e, usdcIn);
    bool reverted = lastReverted;

    assert(nothingIn => reverted, "a deposit of nothing is refused");
}

// AY-RV-03c: a funded SusdsAdapter deposit whose PSM3 quote is under the premium bound's floor is refused.
rule rvAyDepositThroughPsm3RefusesAQuoteUnderTheFloor(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    mathint payerAllowance = ghostERC20Allowances256[usdc][e.msg.sender][_SusdsAdapter];
    require(ghostERC20Balances128[usdc][e.msg.sender] >= to_mathint(usdcIn)
        && (payerAllowance == max_uint256 || payerAllowance >= to_mathint(usdcIn)),
        "SCOPE: a caller holding and approving the amount, as the core does before it deposits");

    mathint premium = _SusdsAdapter.getMaxPremiumBps();
    mathint floorOut = usdcIn * USDC_TO_SUSDS_AY_CVL() * BPS_AY_CVL() / (BPS_AY_CVL() + premium);
    mathint quote = ghostPSM3QuoteExactIn[USDC_AY_CVL()][SUSDS_AY_CVL()][usdcIn][e.block.timestamp];
    bool quoteUnderFloor = quote < floorOut;

    _SusdsAdapter.deposit@withrevert(e, usdcIn);
    bool reverted = lastReverted;

    assert(quoteUnderFloor => reverted, "a deposit quoted under the premium bound's floor is refused");
}
