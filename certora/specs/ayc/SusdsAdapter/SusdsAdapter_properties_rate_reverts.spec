// What refuses a deposit at one rate; in the premium bound the core can pull the pocket's pay up to value. Own file: its own definitions.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";
import "setup/SusdsAdapter_properties_rate_reverts_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The adapter's deposit and its withdrawal of the pocket's pay up to the position's value, over PSM3 priced at one
// rate per block.

// --- reverts ---

// AY-RV-03a: at one rate, funded deposits fail only for strangers, overflow, zero, low or unpaid quotes.
rule rvAyDepositThroughPsm3AtOneRateFailsOnlyOnTheCallerAnOverflowNothingOrTheQuote(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    mathint payerAllowance = ghostERC20Allowances256[usdc][e.msg.sender][_SusdsAdapter];
    require(ghostERC20Balances128[usdc][e.msg.sender] >= to_mathint(usdcIn)
        && (payerAllowance == max_uint256 || payerAllowance >= to_mathint(usdcIn)),
        "SCOPE: a caller holding and approving the amount, as the core does before it deposits");

    mathint premium = _SusdsAdapter.getMaxPremiumBps();
    mathint floorOut = usdcIn * USDC_TO_SUSDS_AY_CVL() * BPS_AY_CVL() / (BPS_AY_CVL() + premium);
    mathint quote = saSusdsBoughtAtTheBlocksRate(e, usdcIn);
    bool callerNotCore = e.msg.sender != _SusdsAdapter.metaVifi();
    bool basisOverflows = ghostAyPrincipal256 + usdcIn > max_uint256;
    bool nothingIn = usdcIn == 0;
    bool quoteUnderFloor = quote < floorOut;
    bool psm3Short = ghostERC20Balances128[SUSDS_AY_CVL()][PSM3_AY_CVL()] < quote;

    _SusdsAdapter.deposit@withrevert(e, usdcIn);
    bool reverted = lastReverted;

    assert(reverted => (callerNotCore || basisOverflows || nothingIn || quoteUnderFloor || psm3Short),
        "at one rate a deposit fails only for a stranger, overflow, nothing, a low or unpaid quote");
}

// AY-RV-03d: at one PSM3 rate a funded, approved deposit of no USDC is refused.
rule rvAyDepositThroughPsm3AtOneRateRefusesNothing(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    mathint payerAllowance = ghostERC20Allowances256[usdc][e.msg.sender][_SusdsAdapter];
    require(ghostERC20Balances128[usdc][e.msg.sender] >= to_mathint(usdcIn)
        && (payerAllowance == max_uint256 || payerAllowance >= to_mathint(usdcIn)),
        "SCOPE: a caller holding and approving the amount, as the core does before it deposits");

    bool nothingIn = usdcIn == 0;

    _SusdsAdapter.deposit@withrevert(e, usdcIn);
    bool reverted = lastReverted;

    assert(nothingIn => reverted, "at one rate a deposit of nothing is refused");
}

// AY-RV-03e: at one PSM3 rate a funded, approved deposit quoted under the premium floor is refused.
rule rvAyDepositThroughPsm3AtOneRateRefusesAQuoteUnderTheFloor(env e, uint256 usdcIn) {
    setupBaseAYCAdapterValidState(e);

    address usdc = _SusdsAdapter.usdc();
    mathint payerAllowance = ghostERC20Allowances256[usdc][e.msg.sender][_SusdsAdapter];
    require(ghostERC20Balances128[usdc][e.msg.sender] >= to_mathint(usdcIn)
        && (payerAllowance == max_uint256 || payerAllowance >= to_mathint(usdcIn)),
        "SCOPE: a caller holding and approving the amount, as the core does before it deposits");

    mathint premium = _SusdsAdapter.getMaxPremiumBps();
    mathint floorOut = usdcIn * USDC_TO_SUSDS_AY_CVL() * BPS_AY_CVL() / (BPS_AY_CVL() + premium);
    mathint quote = saSusdsBoughtAtTheBlocksRate(e, usdcIn);
    require(quote < floorOut,
        "SCOPE: a quote under the premium bound's floor, the claim's own case; it says nothing at or above it");

    _SusdsAdapter.deposit@withrevert(e, usdcIn);
    bool reverted = lastReverted;

    assert(reverted, "at one rate a deposit quoted under the premium bound's floor is refused");
}

// --- reachability ---

// SA-RC-06a: within the premium bound, the core can withdraw the pocket's pay up to the value.
rule rcAySusdsAtOneRateTheCoreCanWithdrawThePocketsPayUpToTheValue(env e) {
    setupBaseAYCAdapterValidState(e);
    require(saRateWithinThePremiumBound(e),
        "SCOPE: the witness is priced at an sUSDS rate within the adapter's premium bound");

    address usdc = _SusdsAdapter.usdc();
    address core = _SusdsAdapter.metaVifi();
    uint256 amount = saRatePocketPayUpToTheValue(e);
    bool promised = saRateWithdrawalPromised(e, amount, usdc, core);

    _SusdsAdapter.withdrawExact(e, amount, core);

    satisfy(promised, "within the bound a withdrawal of the pocket's pay up to the value completes");
}
