// Whether the exit root and the exact-output net are computed for real amounts at every rate. Own file: by topic only.

import "../MetaVifi_math/MetaVifi_math_slice.spec";
import "../setup/math/MetaVifi_math_slice_root_width_definitions.spec";

// --- Definitions ---

// The protocol rate the exit root is asked at is not zero.
definition MV_EXIT_ROOT_RATE_NONZERO(uint256 pR) returns bool = pR != 0;

// --- high_level ---

// MV-HL-285: for realistic amounts and a nonzero 128-bit rate, an exit root that exists is computed.
// NOTE: The protocol rate is the core's own, not a gate print, so 128 bits bound it here; the amounts' widths are the
// definitions'.
rule hlMvTheExitRootSizesEveryExitOfTheAdmittedWidths(env e, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    require(e.msg.value == 0, "SCOPE: no ether sent to a pure wrapper");
    require(exitF <= MV_ROOT_FIAT_WIDTH() && yF <= MV_ROOT_FIAT_WIDTH() && xR <= MV_ROOT_DOLLAR_WIDTH(),
        "SCOPE: the exit and the fiat reserve within the fiat width, the redemption-token reserve within the dollar's");
    require(pR <= MAX_INPUT_MATH_SLICE(), "SCOPE: the protocol rate within 128 bits");
    bool real = MV_EXIT_ROOT_IS_REAL(exitF, xR, yF, pR);

    _MetaVifiMath.optimalR@withrevert(e, exitF, xR, yF, pR);

    assert(MV_EXIT_ROOT_RATE_NONZERO(pR) && real => !lastReverted, "an exit with a real root is sized");
}

// MV-HL-286: within real widths, the exact-output net is computed for every target at an admitted rate.
// NOTE: The gate admits a rate r only with 1e18 < r < 100000e18 (OracleGate._admitted, at registration, poke and
// reset). The last two scopes keep the root's divisors above zero: its leading coefficient and the reserve at a
// crossing.
rule hlMvTheExactOutNetIsComputedForEveryTargetOfTheAdmittedWidths(env e, uint256 ftOut, uint256 oR, uint256 lam,
    uint256 budget, uint256 sR, uint256 xR, uint256 yF)
{
    require(e.msg.value == 0, "SCOPE: no ether sent to a pure wrapper");
    require(ftOut <= MV_ROOT_FIAT_WIDTH() && yF <= MV_ROOT_FIAT_WIDTH() && budget <= MV_ROOT_DOLLAR_WIDTH()
        && sR <= MV_ROOT_DOLLAR_WIDTH() && xR <= MV_ROOT_DOLLAR_WIDTH(),
        "SCOPE: the target and the fiat reserve within the fiat width, the headroom, supply and reserve the dollar's");
    require(lam <= MV_ROOT_FUNDING_WIDTH(), "SCOPE: the funding rate within its width, about 74 times par");
    require(oR > 10^18 && oR < 100000 * 10^18, "SCOPE: the reference rate in the gate's admitted range");
    require(oR * lam >= 10^18, "SCOPE: the reference and funding rates leave the leading coefficient above zero");
    require(xR > 0, "SCOPE: the vpAMM holds redemption tokens");

    _MetaVifiMath.netForFtOut@withrevert(e, ftOut, oR, lam, budget, sR, xR, yF);

    assert(!lastReverted, "the exact-output net is computed");
}

// --- reverts ---

// MV-RV-262: the exit root refuses a zero protocol rate.
rule rvMvTheExitRootRefusesAZeroRate(env e, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    require(!MV_EXIT_ROOT_RATE_NONZERO(pR), "SCOPE: a zero rate, the one condition this rule breaks");

    _MetaVifiMath.optimalR@withrevert(e, exitF, xR, yF, pR);

    assert(lastReverted, "a zero protocol rate is refused");
}
