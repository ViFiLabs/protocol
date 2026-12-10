// A float draw past what the loss leaves, against the rounding dust the core tolerates. Own file: the dust's two sides.

import "MetaVifi_high_level_float_draw.spec";

// SAFE: retyped AYC_ROUNDING_DUST of MetaVifi.sol, AYC_ROUNDING_UNIT of IBaseAYCAdapter.sol (one raw unit)
definition AYC_ROUNDING_DUST_HL_CVL() returns mathint = 1;

// MV-HL-30a: drawFloat refuses a draw above the float the unbooked loss leaves, once that loss tops the dust.
// NOTE: The float_draw rule restated for the final code, whose drawFloat tolerates a loss of at most the dust.
rule hlMvADrawPastTheFloatALossAboveTheDustLeavesIsRefused(env e, uint256 amount) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;

    _MetaVifi.drawFloat@withrevert(e, amount);

    assert(amount > ceiling && residual > AYC_ROUNDING_DUST_HL_CVL() => lastReverted,
        "a draw past the float net of a loss above the dust is refused");
}

// MV-RC-248: a draw past the float the loss leaves can return, when that loss is at most the dust.
rule rcMvADrawCanPassTheFloatByTheDustOfALoss(env e, uint256 amount) {
    SETUP_MV(e, e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint ceiling = ghostMvAU256 > residual ? ghostMvAU256 - residual : 0;

    _MetaVifi.drawFloat(e, amount);

    satisfy(amount > ceiling && residual <= AYC_ROUNDING_DUST_HL_CVL(),
        "a draw past the float net of a dust loss returns");
}
