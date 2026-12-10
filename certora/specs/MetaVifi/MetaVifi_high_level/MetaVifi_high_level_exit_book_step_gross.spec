// An exact-out exit's book step takes the gross and books the fees. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-47: an exact-out exit's book step takes the gross from the escrow and books what it keeps back as fees.
rule hlMvTheExactOutExitBookStepTakesTheGrossAndBooksItsFee(env e, bytes32 id, uint256 usdcOut, uint256 rate) {
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's currency, whose supplies the rule reads");
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(redemptionSupplyBefore > 0
        && to_mathint(rate) == fiatSupplyBefore * WAD_MV_CVL() / redemptionSupplyBefore,
        "SCOPE: the exit's rate is the protocol rate it reads");
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    _MetaVifi.exitExactOutBookStep(e, id, usdcOut, rate);

    mathint taken = escrowBefore - ghostMvOneCurrencySU256;
    assert(taken >= usdcOut && ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore == taken - usdcOut,
        "the escrow pays the gross and the fee books take it less the net");
}
