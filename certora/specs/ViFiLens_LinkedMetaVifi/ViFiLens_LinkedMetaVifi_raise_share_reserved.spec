// The lens counts the USDC reserved for redeemers as cover for a loss. Own file: one fixed start, reached by calls.

import "setup/ViFiLens_LinkedMetaVifi_raise_share_start.spec";

// --- high_level ---

// LM-HL-10: from one real start, the lens reports the share of a loss a raise asks.
// UNSAFE: one currency, one funded redemption, a venue freshly priced 65,000 USDC under its mark; we lose other starts
rule hlLmTheLensReportsTheShareARaiseAsks(env e) {
    setupLensRaiseShare(e);
    bytes32 id = pinLensRaiseShareStart(e);

    uint256 share = realizationShare@withrevert(e, id);
    bool answered = !lastReverted;
    _MetaVifi.raise(e);

    // One currency, whose capacity is above the need, so the raise asks it the whole share
    assert(answered && ghostLensShareAsked[id] && ghostLensShareFirstAsk[id] == share * 10^12,
        "the lens answers with the dollars the raise asks");
}

// --- reachability ---

// LM-RC-02: a raise can ask a currency for dollars while a redemption is reserved.
rule rcLmARaiseAsksACurrencyWhileARedemptionIsReserved(env e) {
    setupLensRaiseShare(e);
    bytes32 id = pinLensRaiseShareStart(e);

    _MetaVifi.raise(e);

    satisfy(ghostLensShareAsked[id] && ghostLensShareFirstAsk[id] == LENS_START_NEED() * 10^12,
        "the raise asks the currency the whole need");
}
