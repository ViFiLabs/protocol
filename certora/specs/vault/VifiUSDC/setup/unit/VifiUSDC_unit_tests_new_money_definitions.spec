// The two functions that bring capital into the vault.

definition VU_NM_CAPITAL_DOOR(method f) returns bool =
    f.selector == sig:deposit(uint256, address).selector
    || f.selector == sig:mint(uint256, address).selector;

// The holders' book (the NAV less the unpaid obligations and the queued fees, in WAD) and the amount as the call's USDC
// reaches the core, and whether it has.
ghost bool ghostVuNmArrived;

ghost mathint ghostVuNmBookAtArrival;

ghost mathint ghostVuNmAmount;
