// A caller's own expansion and contraction, desk off, return no more USDC than it paid. Own file: two trades, BIG.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// One caller outside the core and the PoolManager on the scene's one currency, the OTC desk off.
function requireOneCallerDeskOff(env eA, bytes32 id) {
    setupMetaVifiValidState(eA);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's one currency");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0,
        "SCOPE: the OTC desk off, so every trade's vpAMM leg is the pool's");
    require(eA.msg.sender != _MetaVifi && eA.msg.sender != _MetaVifi.poolManager(),
        "SCOPE: a caller outside the core and the PoolManager");
}

// --- high_level ---

// MV-HL-103: with the OTC desk off, a caller contracting the FT its expansion just returned, in one block, gets back
// no more USDC than the expansion took.
rule hlMvAContractionOfAnExpansionsFtWithTheDeskOffReturnsNoMoreUsdcThanItPaid(env eA, bytes32 id, int256 amountA,
    address recipientA, bytes data)
{
    requireOneCallerDeskOff(eA, id);

    uint256 usdcIn;
    uint256 ftOut;
    usdcIn, ftOut = _MetaVifi.expansion(eA, id, amountA, recipientA, data);
    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _MetaVifi.contraction(eA, id, require_int256(0 - ftOut), recipientA, data);

    assert(usdcOut <= usdcIn, "a caller's own expansion and contraction return no more USDC than it paid");
}
