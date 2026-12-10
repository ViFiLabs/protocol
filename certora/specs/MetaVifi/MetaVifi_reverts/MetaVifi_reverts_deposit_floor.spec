// A Guarantor deposit below its share floor is refused. Own file: the baseline's airlock and waterfall models.

import "../MetaVifi_state_variable_transitions/MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reverts ---

// MV-RV-250: a Guarantor deposit that would mint the owner fewer shares than its floor is refused.
// NOTE: The scene's hook mints a free share count, so the floor is the core's own check on what the hook credited.
rule rvMvAddLiquidityRefusesFewerSharesThanItsFloor(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the deposit goes to the registered currency");
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    mathint sharesBefore = ghostSsCvlShares256[ssHook][owner];

    _MetaVifi.addLiquidity@withrevert(e, id, owner, ftAmount, fiatAmount, minShares);
    bool reverted = lastReverted;

    assert(!reverted => ghostSsCvlShares256[ssHook][owner] - sharesBefore >= to_mathint(minShares),
        "a deposit that goes through mints the owner at least its floor");
}

// --- reachability ---

// MV-RC-241: a Guarantor deposit with a nonzero share floor can go through.
// NOTE: The floor rule asserts over the calls that return; this shows one returns with the floor above zero.
rule rcMvAGuarantorDepositWithAShareFloorCanGoThrough(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the deposit goes to the registered currency");
    require(minShares > 0, "SCOPE: a deposit that names a share floor");

    _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);

    satisfy(true, "a deposit with a share floor goes through");
}
