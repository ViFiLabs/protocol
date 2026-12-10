// An owner's unpaid rent within USDC's supply. Own file: it reads the core model's rent index, which no joint run has.

// An owner's rent earned since the last checkpoint, at the rent index the core model keeps for the bound currency.
definition SS_RENT_EARNED_OF(address o) returns mathint =
    ghostSsShares256[o] * ghostMvCvlRentIndex256[ghostSsCurrencyId] / WAD_SS_CVL() > ghostSsRentDebtOf256[o]
        ? ghostSsShares256[o] * ghostMvCvlRentIndex256[ghostSsCurrencyId] / WAD_SS_CVL() - ghostSsRentDebtOf256[o]
        : 0;

// The rent is USDC the core pays into the hook, booked at WAD scale, so no owner's unpaid rent, pending and earned
// since, passes the token's 128-bit supply raised to WAD; the hook's code holds no such bound.
function requireSsRentBookWithinSupply() {
    require(forall address o. ghostSsRentPendingOf256[o] + SS_RENT_EARNED_OF(o) <= max_uint128 * 10^12,
        "UNSAFE: an owner's pending plus earned rent, a WAD book, fits USDC's 128-bit supply raised by 10^12");
}
