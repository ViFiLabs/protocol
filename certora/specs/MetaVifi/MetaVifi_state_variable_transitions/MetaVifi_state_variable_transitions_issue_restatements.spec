// The defend allowance across a push into the hub. Own file: new rules only.

import "../setup/core/MetaVifi_hub_push_defend_definitions.spec";

// The most a push of amount can lift the defend cap: the cap's share of the push, rounded up, since the cap is
// floored on the four books, the hub among them (MetaVifi._chargeAllocatorDefendBudget).
function mvDefendCapShareOfAPush(env e, uint256 amount) returns mathint {
    return (amount * _MetaVifi.defendCapBps(e) + BPS_MV_CVL() - 1) / BPS_MV_CVL();
}

// --- high_level ---

// MV-HL-114a: hub pushes raise the defend allowance by at most the cap's share of the push.
rule hlMvAHubPushRaisesTheDefendAllowanceByAtMostTheCapsShare(env e, bytes32 id, uint256 amount) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    mathint before = mvDefendAllowance(e);
    mathint share = mvDefendCapShareOfAPush(e, amount);

    _MetaVifi.pushToHub(e, id, amount);

    assert(mvDefendAllowance(e) <= before + share,
        "a push lifts what the Allocator may still spend by at most the cap's share of the push");
}

// MV-HL-115a: without RT supply, hub pushes lift the defend allowance by at most the cap's share.
rule hlMvAHubPushRaisesTheDefendAllowanceByAtMostTheCapsShareWithNoRedemptionSupply(env e, bytes32 id,
    uint256 amount)
{
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 0,
        "SCOPE: the currency has no redemption supply, so the NAV values its pool and parked books at zero");
    mathint before = mvDefendAllowance(e);
    mathint share = mvDefendCapShareOfAPush(e, amount);

    _MetaVifi.pushToHub(e, id, amount);

    assert(mvDefendAllowance(e) <= before + share,
        "a push lifts what the Allocator may still spend by at most the cap's share of the push");
}
