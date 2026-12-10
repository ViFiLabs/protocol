// The three functions that price: a deposit, a mint and an epoch's pricing.

definition VU_MF_PRICING_DOOR(method f) returns bool =
    f.selector == sig:deposit(uint256, address).selector
    || f.selector == sig:mint(uint256, address).selector
    || f.selector == sig:fulfillEpoch().selector;

// The keeper's marks a rule has seen, and what the vault had charged, minted, burned and struck at the first of them.
ghost mathint ghostVuMfMarksSeen;

ghost mathint ghostVuMfFeeClockAtMark;

ghost mathint ghostVuMfFeesAtMark;

ghost mathint ghostVuMfFeeDustAtMark;

ghost mathint ghostVuMfHighWaterMarkAtMark;

ghost mathint ghostVuMfSupplyAtMark;

ghost mathint ghostVuMfOwedAtMark;
