// The vault's book right after the fixed fee change's own mark, which its fees bill on: the twins' record of the
// call's first mark, and the netted NAV and share price the vault reads from the core model's books.

// Whether the rule's first keeper mark has been noted.
persistent ghost bool ghostVuFmMarked;

// The netted NAV in WAD right after the rule's first mark (VifiUSDC.liveNav on the core model's books).
persistent ghost mathint ghostVuFmNavAtMark;

// The float the core model's first mark rebooked.
persistent ghost mathint ghostVuFmFloatAtMark;

// The impairment residual the core model's first mark left.
persistent ghost mathint ghostVuFmResidualAtMark;

// The rest of the NAV the core model's first mark left.
persistent ghost mathint ghostVuFmNavRestAtMark;

// VifiUSDC.liveNav on the core model's books: the core's NAV less the claims and fees owed, floored at zero, in WAD.
definition VU_FM_LIVE_NAV_WAD() returns mathint =
    MV_CVL_NAV_WAD() > (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL()
        ? MV_CVL_NAV_WAD() - (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL() : 0;

// VifiUSDC.sharePrice at a netted NAV and a share supply, in WAD per share, rounded down.
definition VU_FM_PRICE_AT(mathint nav, mathint supply) returns mathint =
    (nav + USDC_TO_WAD_VU_CVL()) * WAD_VU_CVL() / (supply + 10^DECIMALS_OFFSET_VU_CVL());

// Notes the book the rule's first mark leaves; a later mark, a second run from the same saved state, books alike.
function noteVuFmMarkCVL() {
    if (!ghostVuFmMarked) {
        ghostVuFmMarked = true;
        ghostVuFmNavAtMark = VU_FM_LIVE_NAV_WAD();
        ghostVuFmFloatAtMark = ghostMvCvlAU256;
        ghostVuFmResidualAtMark = ghostMvCvlResidual256;
        ghostVuFmNavRestAtMark = ghostMvCvlNavRest256;
    } else {
        require(ghostMvCvlAU256 == ghostVuFmFloatAtMark && ghostMvCvlResidual256 == ghostVuFmResidualAtMark
            && ghostMvCvlNavRest256 == ghostVuFmNavRestAtMark,
            "SAFE: the core's mark is a function of the state, so a run from the same saved state books it alike");
    }
}
