// No call changes a registered currency's terms or rewrites the registry. Own file: its run file brings these rules in.

import "MetaVifi_currency_genesis_valid_state.spec";

// MV-VT-13: no call, a second registration included, changes a registered currency's terms; its theta floor moves
// only through setThetaMin.
// NOTE: Governance moves a live currency's floor through setThetaMin, within the core's band.
rule vtMvRegisteredCurrencyKeepsItsTermsForAnyId(env e, method f, calldataarg args, bytes32 id)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    SETUP_MV(e, e);

    bool registered = ghostMvCurrencyFt[id] != 0;
    address fiatToken = ghostMvCurrencyFt[id];
    address redemptionToken = ghostMvCurrencyRt[id];
    address rateSource = ghostMvCurrencyRateSource[id];
    address rwaFiat = ghostMvCurrencyRwaFiat[id];
    address issuer = ghostMvCurrencyIssuer[id];
    bool ftIsCurrency0 = ghostMvCurrencyFtIsCurrency0[id];
    MetaVifiHarness.Currency vpamm0 = ghostMvCurrencyVpammKeyCurrency0[id];
    MetaVifiHarness.Currency vpamm1 = ghostMvCurrencyVpammKeyCurrency1[id];
    mathint vpammFee = ghostMvCurrencyVpammKeyFee24[id];
    mathint vpammSpacing = ghostMvCurrencyVpammKeyTickSpacing24[id];
    address vpammHooks = ghostMvCurrencyVpammKeyHooks[id];
    MetaVifiHarness.Currency ssamm0 = ghostMvCurrencySsammKeyCurrency0[id];
    MetaVifiHarness.Currency ssamm1 = ghostMvCurrencySsammKeyCurrency1[id];
    mathint ssammFee = ghostMvCurrencySsammKeyFee24[id];
    mathint ssammSpacing = ghostMvCurrencySsammKeyTickSpacing24[id];
    address ssammHooks = ghostMvCurrencySsammKeyHooks[id];
    MetaVifiHarness.Currency varq0 = ghostMvCurrencyVarqKeyCurrency0[id];
    MetaVifiHarness.Currency varq1 = ghostMvCurrencyVarqKeyCurrency1[id];
    mathint varqFee = ghostMvCurrencyVarqKeyFee24[id];
    mathint varqSpacing = ghostMvCurrencyVarqKeyTickSpacing24[id];
    address varqHooks = ghostMvCurrencyVarqKeyHooks[id];
    mathint provision = ghostMvCurrencyProvision256[id];
    mathint premium = ghostMvCurrencyPremium256[id];
    mathint buffer = ghostMvCurrencyBuffer256[id];
    mathint gamma = ghostMvCurrencyGamma256[id];
    mathint alphaBps = ghostMvCurrencyAlphaBps256[id];
    mathint genesisOr = ghostMvCurrencyGenesisOr256[id];
    mathint thetaMin = ghostMvThetaMinOf256[id];

    f(e, args);

    assert(registered => ghostMvCurrencyFt[id] == fiatToken && ghostMvCurrencyRt[id] == redemptionToken
        && ghostMvCurrencyRateSource[id] == rateSource && ghostMvCurrencyRwaFiat[id] == rwaFiat
        && ghostMvCurrencyIssuer[id] == issuer, "a registered currency keeps its tokens, rate source and issuer");
    assert(registered => ghostMvCurrencyFtIsCurrency0[id] == ftIsCurrency0
        && ghostMvCurrencyVpammKeyCurrency0[id] == vpamm0 && ghostMvCurrencyVpammKeyCurrency1[id] == vpamm1
        && ghostMvCurrencyVpammKeyFee24[id] == vpammFee && ghostMvCurrencyVpammKeyTickSpacing24[id] == vpammSpacing
        && ghostMvCurrencyVpammKeyHooks[id] == vpammHooks, "a registered currency keeps its vpAMM pool key");
    assert(registered => ghostMvCurrencySsammKeyCurrency0[id] == ssamm0
        && ghostMvCurrencySsammKeyCurrency1[id] == ssamm1
        && ghostMvCurrencySsammKeyFee24[id] == ssammFee && ghostMvCurrencySsammKeyTickSpacing24[id] == ssammSpacing
        && ghostMvCurrencySsammKeyHooks[id] == ssammHooks, "a registered currency keeps its ssAMM pool key");
    assert(registered => ghostMvCurrencyVarqKeyCurrency0[id] == varq0 && ghostMvCurrencyVarqKeyCurrency1[id] == varq1
        && ghostMvCurrencyVarqKeyFee24[id] == varqFee && ghostMvCurrencyVarqKeyTickSpacing24[id] == varqSpacing
        && ghostMvCurrencyVarqKeyHooks[id] == varqHooks, "a registered currency keeps its VARQ pool key");
    assert(registered => ghostMvCurrencyProvision256[id] == provision && ghostMvCurrencyPremium256[id] == premium
        && ghostMvCurrencyBuffer256[id] == buffer && ghostMvCurrencyGamma256[id] == gamma
        && ghostMvCurrencyAlphaBps256[id] == alphaBps && ghostMvCurrencyGenesisOr256[id] == genesisOr,
        "a registered currency keeps its fee terms");
    assert(registered && f.selector != sig:setThetaMin(bytes32, uint256).selector
        => ghostMvThetaMinOf256[id] == thetaMin, "outside setThetaMin, a registered currency keeps its theta floor");
}

// MV-VT-14: the currency registry never shortens and never rewrites an id it lists.
rule vtMvRegistryListOnlyGrows(env e, method f, calldataarg args, uint256 i)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) } {
    SETUP_MV(e, e);

    mathint lengthBefore = ghostMvCurrencyIdsLength;
    bytes32 listedBefore = ghostMvCurrencyIdsElements[i];

    f(e, args);

    assert(ghostMvCurrencyIdsLength >= lengthBefore, "the currency registry never shortens");
    assert(i < lengthBefore => ghostMvCurrencyIdsElements[i] == listedBefore,
        "every position listed before the call keeps its id");
}
