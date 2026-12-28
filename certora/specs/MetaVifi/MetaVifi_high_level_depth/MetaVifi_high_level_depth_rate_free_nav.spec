// A depth addition never goes past a fresh oracle rate by more than its legs' rounding, from a rate at or below it. Own file: its free nav.

import "../MetaVifi_high_level/MetaVifi_high_level.spec";
import "../setup/libmodels/WaterfallLib_navwad_free.spec";

// The depth addition's rate claim with the NAV free per call, the function's own NAV check its only reader.

// MV-HL-18a: starting at or below a fresh oracle rate, depth additions pass it only by rounding.
// NOTE: The NAV is free per call; the function reads it only in its NAV check, so a free NAV only adds paths.
rule hlMvDepthAdditionNeverPassesTheOracleRateByMoreThanRoundingWithTheNavFree(env e, bytes32 id,
    uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    address source = ghostMvOneCurrencyRateSource;
    mathint oR = ghostOgCvlRate256[source][id];
    require(!ogIsStaleCVL(source, id, e), "SCOPE: a fresh oracle rate, which the mint's funding rate reads");
    mathint f0 = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint r0 = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(f0 * WAD_MV_CVL() <= oR * r0, "SCOPE: the protocol rate at or below the oracle rate before the call");
    mathint bound = DEPTH_ROUNDING_BOUND_MV(oR, usdcFromHub * USDC_TO_WAD_MV_CVL());

    _MetaVifi.addDepth(e, id, usdcFromHub);

    mathint f1 = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint r1 = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(f1 * WAD_MV_CVL() <= oR * r1 + bound,
        "a depth addition never passes the oracle rate by more than its legs' rounding");
}
