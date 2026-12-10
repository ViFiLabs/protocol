// An expansion's fee is booked rounded up, desk off. Own file: by topic only; it could join high_level_expansion_books_sum.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/currency/MetaVifi_high_level_expansion_over_steps_cuts.spec";

// --- high_level ---

// MV-HL-12: an expansion with the OTC desk off raises the two fee books by its fee on the input, rounded up.
// NOTE: Assert carried by its halves, exact out and exact in; reach witnessed at one zero-fee point, no rounding.
// PROVED: hlMvAnExactOutExpansionWithTheDeskOffBooksItsFeeRoundedUp
// PROVED: hlMvAnExactInExpansionWithTheDeskOffBooksItsFeeRoundedUp
rule hlMvExpansionWithTheDeskOffBooksItsFeeRoundedUp(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so the mint takes the whole input");

    mathint gamma = ghostMvOneCurrencyGamma256;
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    assert(ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore
        == (usdcIn * gamma + WAD_MV_CVL() - 1) / WAD_MV_CVL(), "the two fee books gain the input's fee, rounded up");
}
