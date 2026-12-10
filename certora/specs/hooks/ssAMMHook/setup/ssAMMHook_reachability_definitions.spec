// The helper functions of the ssAMMHook reachability spec, which imports this file.

// The invariant the curve gives two reserves in token units, each lifted to WAD by its frozen scale, as the
// high-level spec reads it; no conf imports both specs.
function ssInvariantOf(mathint reserveA, mathint scaleA, mathint reserveB, mathint scaleB) returns mathint {
    uint256 wadA = require_uint256(reserveA * scaleA);
    uint256 wadB = require_uint256(reserveB * scaleB);
    return ghostSsAMMMathD(wadA, wadB, _ssAMMHook.amplification());
}
