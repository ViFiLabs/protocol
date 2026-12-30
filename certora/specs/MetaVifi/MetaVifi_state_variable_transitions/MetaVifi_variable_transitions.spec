// What may move a currency's books, supplies and the core's USDC. Own file: its run files add each setup.

import "../MetaVifi_state/MetaVifi_valid_state.spec";

// MV-VT-01a: apart from swaps, a terminated currency's fiat escrow never rises.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvTerminatedEscrowNeverRises(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint escrowBefore = ghostMvOneCurrencySU256;

    f(e, args);

    assert(terminatedBefore => ghostMvOneCurrencySU256 <= escrowBefore, "a terminated currency's escrow never rises");
}

// MV-VT-02: apart from swaps, no call raises a terminated currency's rent book.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvTerminatedRentBookNeverRises(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    f(e, args);

    assert(terminatedBefore => ghostMvOneCurrencyBU256 <= rentBookBefore,
        "a terminated currency's rent book never rises");
}

// MV-VT-03: apart from swaps, a terminated currency's FT supply only falls.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvTerminatedCurrencyIssuesNoTokens(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    f(e, args);

    assert(terminatedBefore => ghostERC20TotalSupply256[ghostMvOneCurrencyFt] <= fiatSupplyBefore,
        "a terminated currency's fiat supply never rises");
}

// MV-VT-03a: apart from swaps, a terminated currency's RT supply and position hold.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvTerminatedRedemptionSupplyAndPositionHold(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint positionBefore = ghostMvOneCurrencyXR256;

    f(e, args);

    assert(terminatedBefore => ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == redemptionSupplyBefore,
        "a terminated currency mints and burns no redemption token");
    assert(terminatedBefore => ghostMvOneCurrencyXR256 == positionBefore,
        "a terminated currency's position book stays fixed");
}

// MV-VT-04: apart from swaps, the reservation moves only through reserveFloat, releaseFloat and drawFloat.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvReservationMovesOnlyThroughItsVaultCalls(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint reservedBefore = ghostMvAResU256;

    f(e, args);

    assert(ghostMvAResU256 != reservedBefore
        => f.selector == sig:reserveFloat(uint256).selector
            || f.selector == sig:releaseFloat(uint256).selector
            || f.selector == sig:drawFloat(uint256).selector,
        "only the vault's three float calls move the reservation");
}

// MV-VT-06: apart from swaps and termination, only the vault's payments and hub pulls raise the float.
// SCOPE: baseline only, the mark lane's mark a free model; the waterfall slice proves the real mark never raises it
// UNSAFE: the mark, the write-down and registration are not checked
rule vtMvFloatRisesOnlyByADepositOrAHubPull(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint floatBefore = ghostMvAU256;

    f(e, args);

    assert(ghostMvAU256 > floatBefore
        => f.selector == sig:putFloat(uint256).selector
            || f.selector == sig:pullFromHub(bytes32, uint256).selector,
        "only a vault deposit or a hub pull raises the float");
}

// MV-VT-07: apart from swaps, the manager's purse moves only through accrueManagerFee and collectManagerFee.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvManagerPurseMovesOnlyThroughItsFees(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint purseBefore = ghostMvTU256;

    f(e, args);

    assert(ghostMvTU256 != purseBefore
        => f.selector == sig:accrueManagerFee(uint256).selector
            || f.selector == sig:collectManagerFee(address, uint256).selector,
        "only the two manager fee calls move the purse");
}

// MV-VT-09: apart from swaps, a registered currency's terms never change, except its alpha share through setAlphaBps.
// NOTE: The terms are its tokens, rate source, issuer, pool keys, fee and genesis terms, not its theta floor.
// NOTE: Governance moves a live currency's alpha share through setAlphaBps.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvRegisteredCurrencyKeepsItsTerms(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool registered = ghostMvOneCurrencyFt != 0;
    address fiatToken = ghostMvOneCurrencyFt;
    address redemptionToken = ghostMvOneCurrencyRt;
    address rateSource = ghostMvOneCurrencyRateSource;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    address issuer = ghostMvOneCurrencyIssuer;
    bool ftIsCurrency0 = ghostMvOneCurrencyFtIsCurrency0;
    MetaVifiHarness.Currency vpamm0 = ghostMvOneCurrencyVpammKeyCurrency0;
    MetaVifiHarness.Currency vpamm1 = ghostMvOneCurrencyVpammKeyCurrency1;
    mathint vpammFee = ghostMvOneCurrencyVpammKeyFee24;
    mathint vpammSpacing = ghostMvOneCurrencyVpammKeyTickSpacing24;
    address vpammHooks = ghostMvOneCurrencyVpammKeyHooks;
    MetaVifiHarness.Currency ssamm0 = ghostMvOneCurrencySsammKeyCurrency0;
    MetaVifiHarness.Currency ssamm1 = ghostMvOneCurrencySsammKeyCurrency1;
    mathint ssammFee = ghostMvOneCurrencySsammKeyFee24;
    mathint ssammSpacing = ghostMvOneCurrencySsammKeyTickSpacing24;
    address ssammHooks = ghostMvOneCurrencySsammKeyHooks;
    MetaVifiHarness.Currency varq0 = ghostMvOneCurrencyVarqKeyCurrency0;
    MetaVifiHarness.Currency varq1 = ghostMvOneCurrencyVarqKeyCurrency1;
    mathint varqFee = ghostMvOneCurrencyVarqKeyFee24;
    mathint varqSpacing = ghostMvOneCurrencyVarqKeyTickSpacing24;
    address varqHooks = ghostMvOneCurrencyVarqKeyHooks;
    mathint provision = ghostMvOneCurrencyProvision256;
    mathint premium = ghostMvOneCurrencyPremium256;
    mathint buffer = ghostMvOneCurrencyBuffer256;
    mathint gamma = ghostMvOneCurrencyGamma256;
    mathint alphaBps = ghostMvOneCurrencyAlphaBps256;
    mathint genesisOr = ghostMvOneCurrencyGenesisOr256;

    f(e, args);

    assert(registered => ghostMvOneCurrencyFt == fiatToken && ghostMvOneCurrencyRt == redemptionToken
        && ghostMvOneCurrencyRateSource == rateSource && ghostMvOneCurrencyRwaFiat == rwaFiat
        && ghostMvOneCurrencyIssuer == issuer, "a registered currency keeps its tokens, rate source and issuer");
    assert(registered => ghostMvOneCurrencyFtIsCurrency0 == ftIsCurrency0
        && ghostMvOneCurrencyVpammKeyCurrency0 == vpamm0 && ghostMvOneCurrencyVpammKeyCurrency1 == vpamm1
        && ghostMvOneCurrencyVpammKeyFee24 == vpammFee && ghostMvOneCurrencyVpammKeyTickSpacing24 == vpammSpacing
        && ghostMvOneCurrencyVpammKeyHooks == vpammHooks, "a registered currency keeps its vpAMM pool key");
    assert(registered => ghostMvOneCurrencySsammKeyCurrency0 == ssamm0 && ghostMvOneCurrencySsammKeyCurrency1 == ssamm1
        && ghostMvOneCurrencySsammKeyFee24 == ssammFee && ghostMvOneCurrencySsammKeyTickSpacing24 == ssammSpacing
        && ghostMvOneCurrencySsammKeyHooks == ssammHooks, "a registered currency keeps its ssAMM pool key");
    assert(registered => ghostMvOneCurrencyVarqKeyCurrency0 == varq0 && ghostMvOneCurrencyVarqKeyCurrency1 == varq1
        && ghostMvOneCurrencyVarqKeyFee24 == varqFee && ghostMvOneCurrencyVarqKeyTickSpacing24 == varqSpacing
        && ghostMvOneCurrencyVarqKeyHooks == varqHooks, "a registered currency keeps its VARQ pool key");
    assert(registered => ghostMvOneCurrencyProvision256 == provision && ghostMvOneCurrencyPremium256 == premium
        && ghostMvOneCurrencyBuffer256 == buffer && ghostMvOneCurrencyGamma256 == gamma
        && (ghostMvOneCurrencyAlphaBps256 == alphaBps || f.selector == sig:setAlphaBps(bytes32, uint256).selector)
        && ghostMvOneCurrencyGenesisOr256 == genesisOr,
        "a registered currency keeps its fee terms, its alpha share outside setAlphaBps");
}

// MV-VT-09a: apart from swaps, a registered currency's theta floor moves only through setThetaMin.
// NOTE: Governance moves a live currency's floor through setThetaMin, within the core's band.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvRegisteredCurrencyThetaFloorMovesOnlyThroughSetThetaMin(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool registered = ghostMvOneCurrencyFt != 0;
    mathint thetaMin = ghostMvOneThetaMinOf256;

    f(e, args);

    assert(registered && f.selector != sig:setThetaMin(bytes32, uint256).selector
        => ghostMvOneThetaMinOf256 == thetaMin, "outside setThetaMin, a registered currency keeps its theta floor");
}

// MV-VT-10: once set, the vault, factory and keeper addresses never change.
// NOTE: Read at every other function. That each setter refuses a second binding has its own rule:
// rvMvASecondVaultBindingReverts for the vault, and its twins for the factory and the keeper.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
rule vtMvWiringIsSetOnce(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    address vaultBefore = ghostMvVault;
    address factoryBefore = ghostMvFactory;
    address keeperBefore = ghostMvKeeper;

    f(e, args);

    assert(vaultBefore != 0 => ghostMvVault == vaultBefore, "a set vault never moves");
    assert(factoryBefore != 0 => ghostMvFactory == factoryBefore, "a set factory never moves");
    assert(keeperBefore != 0 => ghostMvKeeper == keeperBefore, "a set keeper never moves");
}

// MV-VT-11: apart from swaps, a termination cosign, once given, is never cleared.
// UNSAFE: registration, the mark, the write-down, the raise and termination are not checked; we lose a break in them
rule vtMvCosignIsNeverCleared(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint cosignedBefore = ghostMvOneCosignedAtOf256;

    f(e, args);

    assert(cosignedBefore != 0 => ghostMvOneCosignedAtOf256 != 0, "a given cosign is never cleared");
}

// MV-VT-12: apart from swaps, no call moves the exposure ramp fixed at construction.
// NOTE: The three setters always refuse from this start, so no example shows one returning. Their own rules prove
// it: rvMvASecondVaultBindingReverts for the vault, and its twins for the factory and the keeper.
// UNSAFE: initialize, the ramp's only writer, is not in the scene. Registration, mark, write-down, raise, termination and upgrade are not checked; an upgrade can move the ramp
rule vtMvRampNeverMoves(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint initialBefore = ghostMvAycRampInitialBps256;
    mathint stepBefore = ghostMvAycRampStepBps256;
    mathint ceilingBefore = ghostMvAycRampCeilingBps256;
    mathint windowBefore = ghostMvAycRampWindow256;

    f(e, args);

    assert(ghostMvAycRampInitialBps256 == initialBefore && ghostMvAycRampStepBps256 == stepBefore
        && ghostMvAycRampCeilingBps256 == ceilingBefore && ghostMvAycRampWindow256 == windowBefore,
        "no call moves the exposure ramp");
}

// MV-VT-15: swaps aside, a terminated currency's escrow falls by at most the burned FT's claim value.
// NOTE: The rule is checked per external function, claimFiat among them.
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvTerminatedEscrowFallsAtMostByTheBurnedValue(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint claimRate = ghostMvOneCurrencyLockedD256;

    f(e, args);

    mathint escrowPaid = escrowBefore - ghostMvOneCurrencySU256;
    mathint fiatBurned = fiatSupplyBefore - ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    assert(terminatedBefore => escrowPaid * USDC_TO_WAD_MV_CVL() * claimRate <= fiatBurned * WAD_MV_CVL(),
        "a terminated escrow pays at most the burned supply's value");
}

// MV-VT-18: swaps aside, an already terminated currency's parked fiat only rises, by a stable pool sweep.
// NOTE: «Terminated» is the flag before the call: termination itself sets the flag before it moves the parked fiat.
// UNSAFE: registration, the mark, the write-down, the raise and termination are not checked; we lose a break in them
rule vtMvTerminatedParkedFiatRisesOnlyBySweep(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint parkedBefore = ghostMvOneCurrencyZF256;

    f(e, args);

    mathint parkedAfter = ghostMvOneCurrencyZF256;
    assert(terminatedBefore && parkedAfter != parkedBefore
        => f.selector == sig:sweepssAMM(bytes32).selector && parkedAfter > parkedBefore,
        "only an ssAMM sweep moves a terminated currency's parked fiat, and it raises it");
}

// MV-VT-21: ⭐ USDC leaves the core only as a payout, venue deposit or USDC-fiat liquidity add.
// SCOPE: baseline functions only, without the swap functions and four cut functions
// SCOPE: addLiquidity with rwaFiat equal to USDC pays the hook in USDC
// UNSAFE: swaps, registration, the write-down and a declared termination are not checked
rule vtMvCoreUsdcLeavesOnlyThroughItsPayouts(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];

    f(e, args);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] < usdcBefore
        => f.selector == sig:drawFloat(uint256).selector
            || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
            || f.selector == sig:claimFiat(bytes32, uint256).selector
            || f.selector == sig:claimRent(bytes32, address).selector
            || f.selector == sig:collectManagerFee(address, uint256).selector
            || f.selector == sig:deployIdle(address, uint256).selector
            || (f.selector == sig:addLiquidity(bytes32, address, uint256, uint256, uint256).selector
                && ghostMvOneCurrencyRwaFiat == _MetaVifi.usdc()),
        "the core's USDC leaves only through its payouts");
}

// MV-RC-35: a keeper's sweep of a currency terminated before the call can raise its parked fiat.
// NOTE: The example's start is not real: the exit-depth floor is 0 and two pools charge a fee. The code cannot hold it.
rule rcMvSweepCanRaiseATerminatedCurrencysParkedFiat(env e, bytes32 id) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's one currency");
    require(ghostMvOneCurrencyTerminated, "SCOPE: a currency terminated before the call");
    require(e.msg.sender == ghostMvKeeper, "SCOPE: the keeper calls, as the door's keeper check admits");
    mathint parkedBefore = ghostMvOneCurrencyZF256;

    _MetaVifi.sweepssAMM(e, id);

    satisfy(ghostMvOneCurrencyZF256 > parkedBefore, "a sweep can raise a terminated currency's parked fiat");
}
