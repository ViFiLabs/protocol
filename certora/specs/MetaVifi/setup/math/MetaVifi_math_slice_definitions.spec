// The alias, methods entries, definitions and helper functions of the MetaVifi math slice spec.

using MetaVifiMathHarness as _MetaVifiMath;

// Boundaries / domain constants

// SAFE: retyped internal IOTA (0.1e18) of GenesisMath.sol, which exposes no getter
definition IOTA_MV_CVL() returns mathint = 10^17;

// SAFE: retyped internal MAX_GAMMA of ViFiFactory.sol, which exposes no getter
definition MAX_GAMMA_MV_CVL() returns mathint = 5 * 10^16;

// UNSAFE: every amount and rate the slice feeds the maths fits 128 bits
definition MAX_INPUT_MATH_SLICE() returns mathint = max_uint128;

// The inputs of one grossUp call inside the bounded regime.
function requireMathSliceGrossUp(uint256 net, uint256 gamma) {
    require(net <= MAX_INPUT_MATH_SLICE(), "UNSAFE: the amount fits 128 bits");
    require(gamma <= MAX_GAMMA_MV_CVL(),
        "TRUSTED: ViFiFactory refuses a fee rate above MAX_GAMMA at registration, the only write of gamma");
}

// The inputs of one fundedR call inside the bounded regime.
function requireMathSliceFundedR(uint256 deltaU, uint256 lam, uint256 budget) {
    require(deltaU <= MAX_INPUT_MATH_SLICE() && lam <= MAX_INPUT_MATH_SLICE() && budget <= MAX_INPUT_MATH_SLICE(),
        "UNSAFE: the amount, the funding rate and the headroom fit 128 bits");
}

// The inputs of one netForFtOut call inside the bounded regime.
function requireMathSliceNetForFtOut(uint256 ftOut, uint256 oR, uint256 lam, uint256 budget, uint256 xR, uint256 yF) {
    require(ftOut <= MAX_INPUT_MATH_SLICE() && oR <= MAX_INPUT_MATH_SLICE() && lam <= MAX_INPUT_MATH_SLICE()
        && budget <= MAX_INPUT_MATH_SLICE() && xR <= MAX_INPUT_MATH_SLICE() && yF <= MAX_INPUT_MATH_SLICE(),
        "UNSAFE: the target, the rates, the headroom and the vpAMM reserves fit 128 bits");
}

// The inputs of one optimalR call inside the bounded regime.
function requireMathSliceOptimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) {
    require(exitF <= MAX_INPUT_MATH_SLICE() && xR <= MAX_INPUT_MATH_SLICE() && yF <= MAX_INPUT_MATH_SLICE()
        && pR <= MAX_INPUT_MATH_SLICE(),
        "UNSAFE: the exit amount, the vpAMM reserves and the protocol rate fit 128 bits");
}

// The inputs of one construct call inside the bounded regime.
function requireMathSliceConstruct(uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta) {
    require(provisionWad <= MAX_INPUT_MATH_SLICE() && oR <= MAX_INPUT_MATH_SLICE() && iR <= MAX_INPUT_MATH_SLICE()
        && zeta <= MAX_INPUT_MATH_SLICE(),
        "UNSAFE: the provision, the reference rate, the premium and the buffer share fit 128 bits");
}

// The input of one issuerUsdc call inside the bounded regime.
function requireMathSliceIssuerUsdc(uint256 provision) {
    require(provision <= MAX_INPUT_MATH_SLICE(), "UNSAFE: the provision fits 128 bits");
}

methods {
}
