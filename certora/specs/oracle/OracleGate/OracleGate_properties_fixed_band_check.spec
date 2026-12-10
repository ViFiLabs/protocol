// Band and budget setters refuse exactly a wrong caller, a value out of range or one crossing the other. Own file: by topic only.

import "OracleGate_valid_state_band_within_budget.spec";
import "OracleGate_valid_state_pending_order.spec";
import "setup/OracleGate_fixed_row_definitions.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// --- reverts ---

// OG-RV-11a: setting a band fails exactly for a refused caller, a band out of range or a band above the budget.
rule rvOgSetBandBpsRevertsIffRefusedOutsideTheCapsOrAboveTheBudget(env e, uint64 value) {
    setupOracleGateFixedValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setBandBps(bytes32, uint64).selector);
    bool withinCaps = ogGuardWithinCaps(value, ghostOgGuardMoveBudgetBps64, ghostOgGuardTauO64, ghostOgGuardTauM64,
        ghostOgGuardTauStale64);
    bool aboveBudget = to_mathint(value) > ghostOgGuardMoveBudgetBps64;

    _OracleGate.setBandBps@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(reverted <=> (!allowed || !withinCaps || aboveBudget),
        "setBandBps fails exactly on a refused caller, a band past the caps or a band above the budget");
}

// OG-RV-13a: setting a budget fails exactly for a refused caller, a budget out of range or one below the band.
rule rvOgSetMoveBudgetBpsRevertsIffRefusedOutsideTheCapsOrBelowTheBand(env e, uint64 value) {
    setupOracleGateFixedValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setMoveBudgetBps(bytes32, uint64).selector);
    bool withinCaps = ogGuardWithinCaps(ghostOgGuardBandBps64, value, ghostOgGuardTauO64, ghostOgGuardTauM64,
        ghostOgGuardTauStale64);
    bool belowBand = ghostOgGuardBandBps64 > to_mathint(value);

    _OracleGate.setMoveBudgetBps@withrevert(e, ghostOgCurrencyId, value);
    bool reverted = lastReverted;

    assert(reverted <=> (!allowed || !withinCaps || belowBand),
        "setMoveBudgetBps fails exactly on a refused caller, a budget past the caps or a budget below the band");
}

// OG-RV-23a: with its band within its budget, an allowed guard change within the caps goes through.
rule rvOgSetGuardAdmitsAnAllowedCallerWithinTheCapsAndTheBudget(env e, DataTypes.OracleGuardParams limits) {
    setupOracleGateFixedValidState(e);

    bool allowed = ogGovernanceAllows(e.msg.sender, sig:setGuard(bytes32, DataTypes.OracleGuardParams).selector);
    bool withinCaps = ogGuardWithinCaps(limits.bandBps, limits.moveBudgetBps, limits.tauO, limits.tauM,
        limits.tauStale);
    require(allowed, "SCOPE: a caller the governance allows");
    require(withinCaps, "SCOPE: limits inside the caps");
    require(limits.bandBps <= limits.moveBudgetBps, "SCOPE: a band within its move budget, as the fixed guard needs");

    _OracleGate.setGuard@withrevert(e, ghostOgCurrencyId, limits);
    bool reverted = lastReverted;

    assert(!reverted, "an allowed guard retune within the caps and its budget always goes through");
}
