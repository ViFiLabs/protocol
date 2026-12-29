// One claim draws the whole float while a venue is one unit down. Own file: its first rule is expected to fail.

import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/core/MetaVifi_admitted_start_definitions.spec";
import "../setup/waterfall/MetaVifi_waterfall_slice_read_word.spec";
import "../setup/core/MetaVifi_whole_reserved_float_example_definitions.spec";

// --- high_level ---

// MV-HL-30b: drawFloat refuses the whole float while a loss of one unit is unbooked.
// UNSAFE: one currency, one venue of 100,000 USDC and one claim of 308,726.25 USDC, the whole float.
rule hlMvADrawOfTheWholeFloatIsRefusedWhileALossOfOneUnitStands(env e) {
    setupMvWholeFloatExample(e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);

    _MetaVifi.drawFloat@withrevert(e, MV_WHOLE_FLOAT_CLAIM());

    assert(residual == 1 => lastReverted, "a draw of the whole float is refused while one unit of loss stands");
}

// --- reachability ---

// MV-RC-299: a draw of the whole float can go through and pay one unit less.
rule rcMvADrawOfTheWholeFloatCanPayOneUnitLess(env e) {
    setupMvWholeFloatExample(e);
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);

    uint256 delivered = _MetaVifi.drawFloat(e, MV_WHOLE_FLOAT_CLAIM());

    satisfy(residual == 1 && delivered == MV_WHOLE_FLOAT_CLAIM() - 1 && ghostMvAU256 == 0 && ghostMvAResU256 == 0,
        "the draw pays 308,726.249999 USDC and empties the float and its reservation");
}
