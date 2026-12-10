// An expansion's fee is booked rounded up, desk off, once per sign of the amount. Own file: the split by sign.

import "MetaVifi_high_level_expansion_fee.spec";

// MV-HL-12a: an exact-out expansion with the OTC desk off raises the two fee books by its fee on the input, rounded up.
rule hlMvAnExactOutExpansionWithTheDeskOffBooksItsFeeRoundedUp(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so the mint takes the whole input");
    require(amount > 0, "SAFE: the exact-out half; its exact-in twin takes the rest, and a zero amount reverts");

    mathint gamma = ghostMvOneCurrencyGamma256;
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    assert(ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore
        == (usdcIn * gamma + WAD_MV_CVL() - 1) / WAD_MV_CVL(), "the two fee books gain the input's fee, rounded up");
}

// MV-HL-12b: an exact-in expansion with the OTC desk off raises the two fee books by its fee on the input, rounded up.
rule hlMvAnExactInExpansionWithTheDeskOffBooksItsFeeRoundedUp(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so the mint takes the whole input");
    require(amount < 0, "SAFE: the exact-in half; its exact-out twin takes the rest, and a zero amount reverts");

    mathint gamma = ghostMvOneCurrencyGamma256;
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    assert(ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore
        == (usdcIn * gamma + WAD_MV_CVL() - 1) / WAD_MV_CVL(), "the two fee books gain the input's fee, rounded up");
}
