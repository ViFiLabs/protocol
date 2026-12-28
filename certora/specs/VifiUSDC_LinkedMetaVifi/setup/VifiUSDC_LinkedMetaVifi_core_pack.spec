// The core's valid state over its global fields, assumed here: proved on the MetaVifi scene, not by this run.

import "../../MetaVifi/setup/MetaVifi_base.spec";

methods {
    function _MetaVifi.pauseMax() external returns (uint256) envfree;
}

function setupVifiUSDCLinkedMetaVifiCoreFacts(env e) {
    mathint pauseBound = _MetaVifi.pauseMax();
    require(ghostMvAResU256 <= ghostMvAU256,
        "UNSAFE: the reservation sits inside the float, unproven past the MetaVifi scene (INV-M06)");
    require(forall mathint i. forall mathint j. 0 <= i && i < j && j < ghostMvCurrencyIdsLength
        => ghostMvCurrencyIdsElements[i] != ghostMvCurrencyIdsElements[j],
        "UNSAFE: the registry lists no currency twice, unproven past the MetaVifi scene (INV-M10)");
    require(ghostMvPausedUntil256 <= e.block.timestamp + pauseBound,
        "UNSAFE: the global pause ends within the pause bound of now, unproven past the MetaVifi scene (INV-M12)");
    require(forall mathint i. 0 <= i && i < ghostMvAycVenuesLength => ghostMvAycListed[ghostMvAycVenuesElements[i]],
        "UNSAFE: every venue in the list is listed, unproven past the MetaVifi scene (INV-M13)");
    require(forall mathint i. forall mathint j. 0 <= i && i < j && j < ghostMvAycVenuesLength
        => ghostMvAycVenuesElements[i] != ghostMvAycVenuesElements[j],
        "UNSAFE: the venue list holds no venue twice, unproven past the MetaVifi scene (INV-M13)");
    // The scene lists at most its two stand-in venues (the base's setup), so a listed venue sits at position 0 or 1.
    require(forall address v. ghostMvAycListed[v]
        => (ghostMvAycVenuesLength > 0 && ghostMvAycVenuesElements[0] == v)
        || (ghostMvAycVenuesLength > 1 && ghostMvAycVenuesElements[1] == v),
        "UNSAFE: every listed venue is in the list, unproven past the MetaVifi scene (INV-M13)");
    require(forall address v. ghostMvAycClosed[v] => ghostMvAycListed[v] && ghostMvAycParamsExposureCap256[v] == 0,
        "UNSAFE: a closed venue is listed at a zero cap, unproven past the MetaVifi scene (INV-M14)");
    require(forall address v. !ghostMvAycListed[v] => (
        ghostMvAycParamsExposureCap256[v] == 0
        && ghostMvAycParamsMaxGainBps256[v] == 0
        && ghostMvAycParamsMaxAge256[v] == 0
        && ghostMvAycParamsFreezeWindow256[v] == 0
        && !ghostMvAycClosed[v]
        && ghostMvAycSilentSince256[v] == 0
        && ghostMvAycMarked256[v] == 0
    ), "UNSAFE: an unlisted venue carries no state, unproven past the MetaVifi scene (INV-M15)");
    require(forall address v. ghostMvAycListed[v]
        => ghostMvAycParamsMaxGainBps256[v] <= 10000 && ghostMvAycParamsFreezeWindow256[v] <= pauseBound,
        "UNSAFE: a listed venue's gain and freeze bounds hold, unproven past the MetaVifi scene (INV-M16)");
    require(ghostMvAdapter == 0,
        "SCOPE: the retired single adapter slot has no writer in the core");
}
