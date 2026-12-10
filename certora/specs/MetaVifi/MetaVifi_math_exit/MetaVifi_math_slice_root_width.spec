// Whether the exit root and the exact-output net are computed for real amounts at every rate. Own file: by topic only.

import "../MetaVifi_math/MetaVifi_math_slice.spec";
import "../setup/math/MetaVifi_math_slice_root_width_definitions.spec";

// --- unit_tests ---

// MV-UT-203: for amounts of real widths and any rate of 128 bits, the exit root refuses only an exit with no real root.
// NOTE: The protocol rate is the core's own, not a gate print, so 128 bits bound it here; the amounts' widths are the
// definitions'.
rule utMvTheExitRootSizesEveryExitOfTheAdmittedWidths(env e, uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    require(e.msg.value == 0, "SCOPE: no ether sent to a pure wrapper");
    require(exitF <= MV_ROOT_FIAT_WIDTH() && yF <= MV_ROOT_FIAT_WIDTH() && xR <= MV_ROOT_DOLLAR_WIDTH(),
        "SCOPE: the exit and the fiat reserve within the fiat width, the redemption-token reserve within the dollar's");
    require(pR <= MAX_INPUT_MATH_SLICE(), "SCOPE: the protocol rate within 128 bits");
    bool real = MV_EXIT_ROOT_IS_REAL(exitF, xR, yF, pR);

    _MetaVifiMath.optimalR@withrevert(e, exitF, xR, yF, pR);

    assert(pR != 0 && real => !lastReverted, "an exit with a real root is sized");
}

// MV-UT-204: at real widths and a reference rate the gate admits, the exact-output net is computed for every target.
// NOTE: The gate admits a rate r only with 1e18 < r < 100000e18 (OracleGate._admitted, at registration, poke and
// reset). The last two scopes keep the root's divisors above zero: its leading coefficient and the reserve at a crossing.
rule utMvTheExactOutNetIsComputedForEveryTargetOfTheAdmittedWidths(env e, uint256 ftOut, uint256 oR, uint256 lam,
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
