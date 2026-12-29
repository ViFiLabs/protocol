// What an expansion books, charges and parks, and how it moves the rate and the pool price. Own file: by topic only.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";
import "../setup/currency/MetaVifi_high_level_expansion_over_steps_cuts.spec";

// --- high_level ---

// MV-HL-12: with the desk off, an expansion books its fee on the input, rounded up.
// NOTE: Assert carried by its halves, exact out and exact in; reach witnessed at one point where nothing rounds.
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

// MV-HL-193: an expansion with the desk off raises escrow, hub and fees by exactly its input.
rule hlMvExpansionRaisesTheBooksByExactlyItsInput(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);

    bool deskOff = ghostMvOneOtcPremiumLimit128 == 0;
    mathint booksBefore = ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256
        + ghostMvOneCurrencyBU256;

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint booksAfter = ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256
        + ghostMvOneCurrencyBU256;

    assert(deskOff => booksAfter == booksBefore + usdcIn, "every dollar the caller pays lands in a currency book");
}

// MV-HL-194: an exact-in expansion with the desk off leaves the parked fiat tokens as they were.
rule hlMvExactInExpansionParksNoFiat(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);

    bool deskOff = ghostMvOneOtcPremiumLimit128 == 0;
    mathint parkedFiatBefore = ghostMvOneCurrencyZF256;

    _MetaVifi.expansion(e, id, amount, recipient, data);

    assert(amount < 0 && deskOff => ghostMvOneCurrencyZF256 == parkedFiatBefore,
        "the minted and the swapped fiat tokens all go to the recipient");
}

// MV-HL-233: with the desk off, an exact-out expansion parks exactly the fiat past its amount.
rule hlMvExactOutExpansionParksItsSurplusFiat(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);
    address pm = _MetaVifi.poolManager();
    require(e.msg.sender != pm, "SAFE: the PoolManager never calls a core door");
    require(recipient != pm, "SCOPE: the fiat is paid to anyone but the PoolManager");
    require(amount > 0, "SCOPE: an exact-out expansion");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the desk off, so the VARQ leg fills it all");

    mathint parkedBefore = ghostMvOneCurrencyZF256;
    mathint supplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint poolBefore = ghostERC20Balances128[ghostMvOneCurrencyFt][pm];

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint made = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] - supplyBefore;
    mathint bought = poolBefore - ghostERC20Balances128[ghostMvOneCurrencyFt][pm];
    assert(ghostMvOneCurrencyZF256 - parkedBefore == made + bought - amount,
        "the parked book keeps what was minted and bought past the amount");
}

// MV-HL-51: up to the oracle rate, desk-off expansions lower the protocol rate only by rounding.
// UNSAFE: an expansion the OTC desk fills, in part or whole, is not checked; we lose those fills
rule hlMvExpansionAtOrBelowOracleRateNeverLowersProtocolRate(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the desk off, so the VARQ leg fills it all");
    mathint oR = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    mathint f0 = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint r0 = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(f0 * WAD_MV_CVL() <= oR * r0, "SCOPE: the protocol rate at or below the oracle rate");

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint f1 = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint r1 = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(f1 * r0 + r0 >= f0 * r1, "with one more fiat unit the ratio is at least where it started");
}

// MV-HL-40: an expansion never raises the pool's price of a redemption token.
// UNSAFE: an expansion the OTC desk fills, in part or whole, is not checked; we lose those fills
rule hlMvExpansionNeverRaisesTheVpammPrice(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);

    address hookAt = ghostMvOneCurrencyVpammKeyHooks;
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    bool ftFirst = ghostMvOneCurrencyFtIsCurrency0;
    // the price of a redemption token is the hook's fiat reserve over its redemption reserve
    mathint ftBefore = ftFirst ? ghostVpammReserve0128[hookAt][pid] : ghostVpammReserve1128[hookAt][pid];
    mathint rtBefore = ftFirst ? ghostVpammReserve1128[hookAt][pid] : ghostVpammReserve0128[hookAt][pid];

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint ftAfter = ftFirst ? ghostVpammReserve0128[hookAt][pid] : ghostVpammReserve1128[hookAt][pid];
    mathint rtAfter = ftFirst ? ghostVpammReserve1128[hookAt][pid] : ghostVpammReserve0128[hookAt][pid];
    assert(ftAfter * rtBefore <= ftBefore * rtAfter,
        "the sale of the minted redemption tokens never lifts their price");
}
