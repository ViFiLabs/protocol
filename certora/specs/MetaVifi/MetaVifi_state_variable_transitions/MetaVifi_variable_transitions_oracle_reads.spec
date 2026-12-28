// Which external functions ask the oracle whether its rate is stale. Own file: the read count each run file keeps.

import "../MetaVifi_state/MetaVifi_valid_state.spec";

// The oracle's staleness reads in one call; each run file's isStale override adds one per read.
persistent ghost mathint ghostMvStaleReads;

// The three external functions that ask: the swaps, whose desk fills check the rate, and the desk's price post.
definition PRICING_DOOR_MV(method f) returns bool =
    f.selector == sig:expansion(bytes32, int256, address, bytes).selector
    || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
    || f.selector == sig:setOtcPrices(bytes32, uint256, uint256).selector;

// MV-VT-47a: in the core, only swaps and price posts ask whether the oracle's rate is stale.
// SCOPE: isStale reads only; rate reads (mintLegs, _usdcInForFtOut, _quote) and _quote's isPending read go uncounted
// UNSAFE: registration of a currency is not checked; we lose a break inside it
rule vtMvOnlySwapsAndPricePostsAskTheOracle(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) && !PRICING_DOOR_MV(f) } {
    SETUP_MV(e, e);
    require(ghostMvStaleReads == 0, "SAFE: the count is this call's alone");

    f(e, args);

    assert(ghostMvStaleReads == 0, "no other function asks whether the oracle's rate is stale");
}

// MV-RC-250: an expansion can ask the oracle whether its rate is stale.
rule rcMvAnExpansionCanAskTheOracle(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    SETUP_MV(e, e);
    require(ghostMvStaleReads == 0, "SAFE: the count is this call's alone");

    _MetaVifi.expansion(e, id, amount, recipient, data);

    satisfy(ghostMvStaleReads > 0, "an expansion's desk leg asks the oracle whether its rate is stale");
}
