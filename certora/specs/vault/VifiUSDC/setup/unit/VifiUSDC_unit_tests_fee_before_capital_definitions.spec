// The two functions that bring capital into the vault.

definition VU_CAPITAL_DOOR(method f) returns bool =
    f.selector == sig:deposit(uint256, address).selector
    || f.selector == sig:mint(uint256, address).selector;

// The fee clock as it stood when the call's USDC reached the core, and whether it has.
ghost mathint ghostVuClockAtArrival64;
ghost bool ghostVuArrived;
