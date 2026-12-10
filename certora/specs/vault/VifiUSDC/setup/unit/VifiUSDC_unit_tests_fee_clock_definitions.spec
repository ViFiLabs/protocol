// The two functions that bring capital into the vault.
definition VU_CAPITAL_DOOR(method f) returns bool =
    f.selector == sig:deposit(uint256, address).selector
    || f.selector == sig:mint(uint256, address).selector;
