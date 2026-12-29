// A rent claim can pay out the whole Beta book. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state_rent_funding.spec";

// --- reachability ---

// MS-RC-16: a rent claim can pay out the whole Beta book.
// NOTE: The example's start is not real: the terminated currency still has hub money, vault fees and parked tokens,
// which termination sets to zero. The code cannot hold it.
rule rcMsARentClaimCanPayTheWholeBetaBook(env e, bytes32 id, address holder) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    requireInvariant rentClaimsStayWithinTheBetaBookAndTheDoorDrift(e);
    requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e);
    // Each other live row is at least 0 by rentDebtWithinEarnedAtTheCoreIndex; the hooks keep each sum to its rows.
    require(holder != 0 => MS_RENT_POTENTIAL() >= WAD_SS_CVL() * ghostSsRentPendingOf256[holder]
        + ghostMvOneRentPerShare256 * ghostSsShares256[holder] - WAD_SS_CVL() * ghostSsRentDebtOf256[holder],
        "SCOPE: the funding sum holds the holder's own row");
    require(ghostMsRentDoorCalls < 10 ^ 12, "SCOPE: fewer than 10^12 door calls since the registration");
    mathint owedUsdc = msClaimableRentWad(holder) / USDC_TO_WAD_SS_CVL();
    mathint betaBefore = ghostMvOneCurrencyBU256;

    uint256 usdcOut = _MetaVifi.claimRent(e, id, holder);

    satisfy(betaBefore > 0 && owedUsdc == betaBefore && to_mathint(usdcOut) == betaBefore,
        "a holder owed exactly the book empties it in one claim");
}
