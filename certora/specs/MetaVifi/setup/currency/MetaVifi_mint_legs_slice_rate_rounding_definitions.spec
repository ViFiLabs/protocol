// The free quotient of the mint legs' light rate rule and the rounding facts it takes, shared with their lemma.

// One quotient per operands and rounding, the same each time the code or the rule asks for it.
persistent ghost ghostMintLegsQuotient(mathint, mathint, mathint, bool) returns uint256;

// The mint's claim: the rate the two supplies give is past the oracle rate by at most the two legs' rounding.
definition MINT_PASSES_ONLY_BY_ROUNDING(mathint fiat, mathint redemption, mathint rate, mathint usdcIn) returns bool =
    fiat * 10^18 <= rate * (redemption + 1) + usdcIn * 10^12 * (10^18 + rate) / 10^18;

// From at or below the oracle rate, the funding rate the mint reads is at most one.
definition MINT_FROM_BELOW_FUNDS_AT_MOST_PAR(mathint fiat, mathint redemption, mathint rate, mathint funding)
    returns bool = fiat * 10^18 <= rate * redemption => funding <= 10^18;

// From at or below the oracle rate, the supplies after the two legs keep the mint's claim: each token moved by its own
// leg, or one token stands on both sides.
definition MINT_FROM_BELOW_KEEPS_THE_CLAIM(mathint fiat, mathint redemption, mathint rate, mathint usdcIn,
    mathint fiatLeg, mathint cut, mathint fiatAfter, mathint redemptionAfter) returns bool =
    fiat * 10^18 <= rate * redemption
        && (fiatAfter == fiat + fiatLeg && redemptionAfter == redemption + usdcIn * 10^12 - cut
            || fiat == redemption && fiatAfter == redemptionAfter)
        => MINT_PASSES_ONLY_BY_ROUNDING(fiatAfter, redemptionAfter, rate, usdcIn);
