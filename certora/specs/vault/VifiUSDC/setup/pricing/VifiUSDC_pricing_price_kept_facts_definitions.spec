// The rounding facts of a share price no call lowers. Own file: the soundness file and the dilution rules share them.

import "VifiUSDC_pricing_rounding_facts_definitions.spec";

// Where a book over a supply is worth no less after than before, by products, the floored share price reads no lower.
function vuPkAPriceKeptByProductsReadsNoLower(mathint n0, mathint s0, mathint n1, mathint s1) returns bool {
    mathint w = USDC_TO_WAD_VU_CVL();
    mathint o = 10^DECIMALS_OFFSET_VU_CVL();
    return n0 >= 0 && s0 >= 0 && n1 >= 0 && s1 >= 0 && (n1 + w) * (s0 + o) >= (n0 + w) * (s1 + o)
        => vuPpPrice(n1, s1) >= vuPpPrice(n0, s0);
}

// A deposit's net joining a book of n (WAD) as the shares it buys join a supply of s never lowers the share price.
function vuPkADepositNeverLowersThePrice(mathint net, mathint n, mathint s) returns bool {
    return vuPpPrice(n + net * USDC_TO_WAD_VU_CVL(), s + vuPpShares(net, n, s)) >= vuPpPrice(n, s);
}

// The net a mint of shares needs, joining a book of n (WAD) as they join a supply of s, never lowers the share price.
function vuPkAMintNeverLowersThePrice(mathint shares, mathint n, mathint s) returns bool {
    return vuPpPrice(n + vuRfNetForShares(shares, n, s) * USDC_TO_WAD_VU_CVL(), s + shares) >= vuPpPrice(n, s);
}
