// Which external functions ask the oracle whether its rate is stale. Own file: the read count each run file keeps.

import "../MetaVifi_state/MetaVifi_valid_state.spec";

// The oracle's staleness reads in one call; each run file's isStale override adds one per read.
persistent ghost mathint ghostMvStaleReads;

// The two external functions that price at the oracle rate: the desk's fills and the mint run inside them.
definition PRICING_DOOR_MV(method f) returns bool =
    f.selector == sig:expansion(bytes32, int256, address, bytes).selector
    || f.selector == sig:contraction(bytes32, int256, address, bytes).selector;

// MV-VT-47: no external function but expansion and contraction asks the oracle whether its rate is stale.
// SCOPE: isStale reads only; rate reads (mintLegs, _usdcInForFtOut, _quote) and _quote's isPending read go uncounted
// SCOPE: registerCurrency is left out of this rule.
rule vtMvANonPricingDoorNeverAsksTheOracle(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) && !PRICING_DOOR_MV(f) } {
    SETUP_MV(e, e);
    require(ghostMvStaleReads == 0, "SAFE: the count is this call's alone");

    f(e, args);

    assert(ghostMvStaleReads == 0, "a door that prices nothing asks the oracle nothing");
}

// MV-RC-250: an expansion can ask the oracle whether its rate is stale, so the count is not blind to reads.
rule rcMvAnExpansionCanAskTheOracle(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    SETUP_MV(e, e);
    require(ghostMvStaleReads == 0, "SAFE: the count is this call's alone");

    _MetaVifi.expansion(e, id, amount, recipient, data);

    satisfy(ghostMvStaleReads > 0, "an expansion's desk leg asks the oracle whether its rate is stale");
}
