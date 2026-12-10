// The helper functions of the ssAMMHook high level spec, which imports this file.

// The invariant the curve gives two reserves in token units, each lifted to WAD by its frozen scale.
function ssInvariantOf(mathint reserveA, mathint scaleA, mathint reserveB, mathint scaleB) returns mathint {
    uint256 wadA = require_uint256(reserveA * scaleA);
    uint256 wadB = require_uint256(reserveB * scaleB);
    return ghostSsAMMMathD(wadA, wadB, _ssAMMHook.amplification());
}

// What an owner's active shares have earned at the rent index since their debt was last re based, clamped at zero.
function ssEarnedSince(address owner, mathint index) returns mathint {
    mathint earned = ghostSsShares256[owner] * index / WAD_SS_CVL();
    return earned > ghostSsRentDebtOf256[owner] ? earned - ghostSsRentDebtOf256[owner] : 0;
}
