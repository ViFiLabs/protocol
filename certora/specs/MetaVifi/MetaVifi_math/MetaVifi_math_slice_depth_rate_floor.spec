// A depth mint lowers a rate at or below the oracle's by rounding at most. Own file: its own depth rate definitions file.

import "../setup/math/MetaVifi_math_slice_depth_rate_floor_definitions.spec";

// --- high_level ---

// MV-HL-268: at or below the oracle rate, a depth mint costs the protocol rate only rounding.
rule hlMvADepthMintAtOrBelowTheOracleRateLowersTheRateByAtMostRounding(env e, uint256 f0, uint256 r0, uint256 oR,
    uint256 deltaU, uint256 budget, bool stale, bool headroomShort)
{
    require(r0 > 0 && oR > 0, "SAFE: the claim's scope asks both, and the rate model divides by each");
    require(f0 * 10^18 <= oR * r0,
        "SCOPE: a protocol rate at or below the oracle rate, the claim's own case; it says nothing above it");
    require(f0 <= MAX_INPUT_MATH_SLICE() && r0 <= MAX_INPUT_MATH_SLICE() && oR <= MAX_INPUT_MATH_SLICE()
        && deltaU <= MAX_INPUT_MATH_SLICE() && budget <= MAX_INPUT_MATH_SLICE(),
        "SCOPE: supplies, rate, dollars and budget under 2^128, the claim's own case");
    mathint lam = mvSliceLambdaCVL(f0, r0, oR, stale, headroomShort);
    mathint ftOut = deltaU * oR / 10^18;
    // the RT supply fundedR reads is r0, the supply the rate divides by (CoreLib.fundedR, c.rt.totalSupply())
    mathint rtOut = _MetaVifiMath.fundedR(e, deltaU, require_uint256(lam), budget, r0);

    assert((f0 + ftOut) * r0 + r0 >= f0 * (r0 + rtOut),
        "with one more fiat unit the ratio is at least where it started");
}
