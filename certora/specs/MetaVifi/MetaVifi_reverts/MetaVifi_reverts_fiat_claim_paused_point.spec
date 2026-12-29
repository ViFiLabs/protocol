// One claim on a closed currency, in a pause and at its end. Own file: its first rule is expected to fail.

import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_one_call_cuts.spec";
import "../setup/termination/MetaVifi_fiat_claim_pause_point_definitions.spec";

// PROVER: both rules call claimFiat alone, so the listing leaves the scene with the calls the shared file cuts
methods {
    function _MetaVifi.listAdapter(address, DataTypes.AdmissionParams) external => NONDET DELETE;
}

// --- reverts ---

// MV-RV-265a: from one real start, a pause refuses no fiat claim that pays once it ends.
// NOTE: The refused claim changes nothing, and the second is the same holder's same claim at the pause's deadline.
// UNSAFE: one closed currency, no venue, one pause of the protocol, one 1,000 USDC claim; we lose other starts
rule rvMvAPauseRefusesNoFiatClaimThatPaysOnceItEndsFromOneStart(env ePaused, env eAfter, bytes32 id) {
    setupMvClaimPausePoint(ePaused, eAfter, id);
    mvClaimPauseWholeRealStart(ePaused, eAfter);

    _MetaVifi.claimFiat@withrevert(ePaused, id, MV_CLAIM_PAUSE_FIAT());
    bool refused = lastReverted;

    mathint paid = _MetaVifi.claimFiat(eAfter, id, MV_CLAIM_PAUSE_FIAT());

    assert(paid > 0 => !refused, "a holder owed dollars gets them in a pause too");
}

// --- reachability ---

// MV-RC-284a: a claim refused in a pause can pay 1,000 USDC at the pause's end.
// UNSAFE: one closed currency, no venue, one pause of the protocol, one 1,000 USDC claim; we lose other starts
rule rcMvAFiatClaimRefusedInAPauseCanPayInFullAtItsEnd(env ePaused, env eAfter, bytes32 id) {
    setupMvClaimPausePoint(ePaused, eAfter, id);
    mvClaimPauseWholeRealStart(ePaused, eAfter);
    address usdc = _MetaVifi.usdc();

    _MetaVifi.claimFiat@withrevert(ePaused, id, MV_CLAIM_PAUSE_FIAT());
    bool refused = lastReverted;

    mathint paid = _MetaVifi.claimFiat(eAfter, id, MV_CLAIM_PAUSE_FIAT());

    satisfy(refused && paid == 1000000000 && ghostERC20Balances128[usdc][eAfter.msg.sender] == 1000000000
        && ghostERC20Balances128[ghostMvOneCurrencyFt][eAfter.msg.sender] == MV_CLAIM_PAUSE_FIAT()
        && ghostMvOneCurrencySU256 == MV_CLAIM_PAUSE_ESCROW() - 1000000000,
        "the pause refuses the claim, and at its end the holder is paid 1,000 USDC out of the escrow");
}
