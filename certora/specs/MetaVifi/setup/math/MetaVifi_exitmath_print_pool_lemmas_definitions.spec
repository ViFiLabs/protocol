// The print point's pool for the ExitMath lemmas on the math slice: its reserves, its rate and the exit's root side.

import "../../MetaVifi_math/MetaVifi_math_slice.spec";

// The curve reserves of the core's position at the print point, redemption and fiat tokens, WAD.
definition XR_AT_THE_PRINT_POOL() returns uint256 = 49999999999999999999999;
definition YF_AT_THE_PRINT_POOL() returns uint256 = 3322499999999999999999992;

// The protocol rate at the print point, fiat tokens per redemption token, WAD.
definition PR_AT_THE_PRINT_POOL() returns uint256 = 1329000000000000000000;

// The exit's equation times (xR - t) * 1e18 at the pool, at t redemption tokens: negative below the exact smaller
// root, positive above it up to xR.
definition EXIT_ROOT_SIDE_AT_THE_PRINT_POOL(mathint t, mathint exitF) returns mathint =
    t * PR_AT_THE_PRINT_POOL() * (XR_AT_THE_PRINT_POOL() - t) + YF_AT_THE_PRINT_POOL() * t * 10^18
        - exitF * (XR_AT_THE_PRINT_POOL() - t) * 10^18;
