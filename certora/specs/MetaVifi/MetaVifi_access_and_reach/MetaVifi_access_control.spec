// Who moves pauses, venues, caps, limits, float and fee purse. Own file: its own definitions file (access_control_definitions).

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "../setup/core/MetaVifi_access_control_definitions.spec";

// MV-AC-01: the protocol-wide pause changes only in a call the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceMovesTheProtocolPause(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint pausedUntilBefore = ghostMvPausedUntil256;

    f(eFunc, args);

    assert(ghostMvPausedUntil256 != pausedUntilBefore => allowed,
        "only a caller the governance allows moves the protocol pause");
}

// MV-AC-02: a currency's pause changes only in a call the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceMovesACurrencysPause(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint pausedUntilBefore = ghostMvOnePausedUntilOf256;

    f(eFunc, args);

    assert(ghostMvOnePausedUntilOf256 != pausedUntilBefore => allowed,
        "only a caller the governance allows moves a currency's pause");
}

// MV-AC-03: a currency's termination co-sign changes only in a call the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceMovesATerminationCosign(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint cosignedBefore = ghostMvOneCosignedAtOf256;

    f(eFunc, args);

    assert(ghostMvOneCosignedAtOf256 != cosignedBefore => allowed,
        "only a caller the governance allows co-signs a termination");
}

// MV-AC-04: a venue's listing changes only in a call the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceMovesAVenuesListing(env e, method f, calldataarg args, address venue)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    bool listedBefore = ghostMvAycListed[venue];

    f(eFunc, args);

    assert(ghostMvAycListed[venue] != listedBefore => allowed,
        "only a caller the governance allows lists or delists a venue");
}

// MV-AC-05: a venue's exposure cap changes only in a call the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceMovesAVenuesExposureCap(env e, method f, calldataarg args, address venue)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint capBefore = ghostMvAycParamsExposureCap256[venue];

    f(eFunc, args);

    assert(ghostMvAycParamsExposureCap256[venue] != capBefore => allowed,
        "only a caller the governance allows moves a venue's exposure cap");
}

// MV-AC-06: a currency's OTC premium limit changes only in calls the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceMovesTheOtcPremiumLimit(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint limitBefore = ghostMvOneOtcPremiumLimit128;

    f(eFunc, args);

    assert(ghostMvOneOtcPremiumLimit128 != limitBefore => allowed,
        "only a caller the governance allows sets the OTC premium limit");
}

// MV-AC-07: a currency's OTC fiat floor changes only in calls the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceMovesTheOtcFiatFloor(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint floorBefore = ghostMvOneOtcFloorZF128;

    f(eFunc, args);

    assert(ghostMvOneOtcFloorZF128 != floorBefore => allowed,
        "only a caller the governance allows sets the OTC parked fiat floor");
}

// MV-AC-08: a currency's defend budget spend changes only in calls the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceMovesTheDefendSpend(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint spentBefore = ghostMvOneDefendSpentOf256;

    f(eFunc, args);

    assert(ghostMvOneDefendSpentOf256 != spentBefore => allowed,
        "only a caller the governance allows spends the defend budget");
}

// MV-AC-09: the float reservation changes only in a call by the vault.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheVaultMovesTheReservation(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    address vaultBefore = ghostMvVault;
    mathint reservedBefore = ghostMvAResU256;

    f(eFunc, args);

    assert(ghostMvAResU256 != reservedBefore => e.msg.sender == vaultBefore, "only the vault moves the reservation");
}

// MV-AC-10: the manager's fee purse grows only in a call by the vault.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheVaultFillsTheManagerPurse(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    address vaultBefore = ghostMvVault;
    mathint purseBefore = ghostMvTU256;

    f(eFunc, args);

    assert(ghostMvTU256 > purseBefore => e.msg.sender == vaultBefore, "only the vault fills the manager's purse");
}

// MV-AC-11: the manager's fee purse shrinks only in a call the governance allows for that function.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule acMvOnlyTheGovernanceDrainsTheManagerPurse(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint purseBefore = ghostMvTU256;

    f(eFunc, args);

    assert(ghostMvTU256 < purseBefore => allowed, "only a caller the governance allows drains the manager's purse");
}

// MV-AC-12: outside the keeper's functions, only a call by the vault or governance grows the float.
// UNSAFE: the keeper's marks, write-downs, raises and closes, and a registration, are not checked
rule acMvFloatGrowsOnlyByTheVaultOrTheGovernance(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    env eFunc;
    SETUP_MV(e, eFunc);

    address vaultBefore = ghostMvVault;
    bool allowed = mvGovernanceAllows(e.msg.sender, f.selector);
    mathint floatBefore = ghostMvAU256;

    f(eFunc, args);

    assert(ghostMvAU256 > floatBefore => e.msg.sender == vaultBefore || allowed,
        "only the vault or a caller the governance allows grows the float");
}
