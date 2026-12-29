// One fiat claim after a loss cut the escrow. Own file: its first rule is expected to fail.

import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_one_call_cuts.spec";
import "../setup/termination/MetaVifi_fiat_claim_cut_point_definitions.spec";
import "../setup/core/MetaVifi_real_whole_start_definitions.spec";

// PROVER: both rules call claimFiat alone, so the listing leaves the scene with the calls the shared file cuts
methods {
    function _MetaVifi.listAdapter(address, DataTypes.AdmissionParams) external => NONDET DELETE;
}

// --- high_level ---

// MV-HL-107c: from one real start, a fiat claim lowers the escrow by its fiat's full value.
// UNSAFE: one closed currency after one venue's total loss, no venue left, one 1,000 USDC claim; we lose other starts
rule hlMvAFiatClaimLowersTheEscrowByTheFlooredQuotientFromOneStart(env e, bytes32 id) {
    setupMvCutClaimPoint(e, id);
    mvRealWholeStart(true);
    mathint escrowBefore = ghostMvOneCurrencySU256;
    uint256 claimRate = require_uint256(ghostMvOneCurrencyLockedD256);

    _MetaVifi.claimFiat(e, id, MV_CUT_CLAIM_FIAT());

    // The claim at the locked rate, rounded down, the same summary the library's own division takes.
    mathint claim = mulDivDownCVL(MV_CUT_CLAIM_FIAT(), 1000000000000000000, claimRate) / 1000000000000;

    assert(escrowBefore - ghostMvOneCurrencySU256 == claim, "the escrow falls by exactly the floored quotient");
}

// --- reachability ---

// MV-RC-305: after a loss cut 60% of the escrow, a 1,000 USDC claim can pay 399.999999.
// UNSAFE: one closed currency after one venue's total loss, no venue left, one 1,000 USDC claim; we lose other starts
rule rcMvAFiatClaimAfterACutCanPayFourTenthsOfItsValue(env e, bytes32 id) {
    setupMvCutClaimPoint(e, id);
    mvRealWholeStart(true);
    address usdc = _MetaVifi.usdc();

    mathint paid = _MetaVifi.claimFiat(e, id, MV_CUT_CLAIM_FIAT());

    satisfy(paid == 399999999 && ghostERC20Balances128[usdc][e.msg.sender] == 399999999
        && ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == 0
        && ghostMvOneCurrencySU256 == 3600000001 && ghostMvOneCurrencySLossU256 == 5400000000,
        "the holder gives up fiat tokens worth 1,000 USDC and is paid 399.999999, the cut part bearing the rest");
}
