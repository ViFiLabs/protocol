// The registry's ids and the mark's books within the USDC's supply, which the gain rate admitted run file imports.

// The registry's first three slots, the ones the mark's loops read: no id twice.
function requireWfRateIdsDistinct() {
    uint256 n = _WaterfallMark.currencyCount();
    bytes32 c0 = _WaterfallMark.currencyAt(0);
    bytes32 c1 = _WaterfallMark.currencyAt(1);
    bytes32 c2 = _WaterfallMark.currencyAt(2);
    require((n <= 1 || c0 != c1) && (n <= 2 || (c2 != c0 && c2 != c1)),
        "TRUSTED: the factory registers an id once (CurrencyExists)");
}

// The idle float plus the list's first venue's value, books in USDC units. The mark's slack is that backing less its
// claims, so a float or purse past it only leaves no gain to book.
function requireWfRateBooksWithinSupply(address token) {
    require(ghostWfTokenBalance[token][_WaterfallMark] + ghostWfVenueValue[_WaterfallMark.venueAt(0)] <= max_uint128,
        "UNSAFE: the idle float plus the venue's value, USDC units, fit the token's 128-bit supply");
}
