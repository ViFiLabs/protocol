// The rounding fact of a mint's net spent on a deposit. Own file: the soundness file and the round trip rule share it.

import "VifiUSDC_pricing_rounding_facts_definitions.spec";

// The net USDC a mint of shares needs at a NAV of n (WAD) over s shares buys at least those shares at the same figures.
function vuMcTheNetBuysTheShares(mathint shares, mathint n, mathint s) returns bool {
    return vuPpShares(vuRfNetForShares(shares, n, s), n, s) >= shares;
}
