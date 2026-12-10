// GenesisMath's Issuer stake restated exactly: no path added or pruned.

import "../math.spec";

methods {
    // SAFE: the Issuer's stake, its share of the provision rounded up, exactly; it never reverts
    function GenesisMath.issuerUsdc(uint256 provision) internal returns (uint256) => issuerUsdcGenesisCVL(provision);
}

// construct runs as code: a CVL summary returning its struct drops paths

// WAD and IOTA of GenesisMath.sol, retyped: internal constants with no getter
definition WAD_GENESIS() returns mathint = 10^18;
definition IOTA_GENESIS() returns mathint = 10^17;

// Calls the summaries answered, so a sanity rule can show they reached the bytecode
persistent ghost mathint ghostGenesisMathHits;

// The Issuer's stake: IOTA of the provision over WAD, rounded up
function issuerUsdcGenesisCVL(uint256 provision) returns uint256 {
    ghostGenesisMathHits = ghostGenesisMathHits + 1;
    return mulDivUpCVL(require_uint256(IOTA_GENESIS()), provision, require_uint256(WAD_GENESIS()));
}
