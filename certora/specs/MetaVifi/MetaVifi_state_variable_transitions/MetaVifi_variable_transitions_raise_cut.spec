// The escrow and rent rules with the part a raise cut counted in. Own file: new rules only, its run files add a setup.

import "MetaVifi_variable_transitions.spec";
import "../setup/currency/MetaVifi_currency_single_cut_books.spec";

// --- variable_transitions ---

// MV-VT-01b: a closed currency's escrow plus its cut part falls only by a fiat claim.
// NOTE: The cut part is what a raise wrote off for a loss. It moves escrow there and leaves the sum.
// NOTE: The claimFiat example's start is not real: its premium is 0 and one address is both USDC and the ssAMM hook.
// The code cannot hold it. A claim reads neither.
// UNSAFE: checked with one registered currency, swaps and registration left out; we lose a second one and those calls
rule vtMvClosedEscrowWithItsCutFallsOnlyByAFiatClaim(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint owedBefore = MV_ONE_ESCROW_WITH_CUT();

    f(e, args);

    assert(terminatedBefore && MV_ONE_ESCROW_WITH_CUT() < owedBefore
        => f.selector == sig:claimFiat(bytes32, uint256).selector,
        "only a fiat claim lowers what a closed currency owes its holders");
}

// MV-VT-05a: a currency's rent plus the part a loss cut falls only by a rent claim.
// NOTE: A raise moves rent to the cut part and leaves the sum.
// UNSAFE: checked with one registered currency, swaps and registration left out; we lose a second one and those calls
rule vtMvRentWithItsCutFallsOnlyByARentClaim(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint owedBefore = MV_ONE_RENT_WITH_CUT();

    f(e, args);

    assert(MV_ONE_RENT_WITH_CUT() < owedBefore => f.selector == sig:claimRent(bytes32, address).selector,
        "only a rent claim lowers what a currency owes its Guarantors");
}

// MV-VT-15a: a closed currency's escrow and cut part fall at most by the burned FT's value.
// NOTE: The value is the burned FT at the rate locked at the close.
// UNSAFE: checked with one registered currency, swaps and registration left out; we lose a second one and those calls
rule vtMvClosedEscrowWithItsCutFallsAtMostByTheBurnedValue(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint owedBefore = MV_ONE_ESCROW_WITH_CUT();
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint claimRate = ghostMvOneCurrencyLockedD256;

    f(e, args);

    mathint settled = owedBefore - MV_ONE_ESCROW_WITH_CUT();
    mathint fiatBurned = fiatSupplyBefore - ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    assert(terminatedBefore => settled * USDC_TO_WAD_MV_CVL() * claimRate <= fiatBurned * WAD_MV_CVL(),
        "a closed currency settles at most the burned supply's value");
}
