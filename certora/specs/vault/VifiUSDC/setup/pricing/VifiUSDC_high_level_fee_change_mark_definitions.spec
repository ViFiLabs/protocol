// The keeper's marks a rule has seen, and the vault's fee clock when the first of them ran.

ghost mathint ghostVuCcMarksSeen;

ghost mathint ghostVuCcFeeClockAtFirstMark;

// The fees billed so far, queued or booked, in WAD with the carried remainder.
definition VU_CC_BILLED_WAD() returns mathint =
    (ghostVuPendingFees256 + ghostMvCvlTU256) * 1000000000000 + ghostVuFeeDustWad256;
