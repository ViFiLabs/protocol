// OpenZeppelin Math answered by the exact integer each function returns; every library refusal stays.

methods {
    // SAFE: the floor of x times y over the denominator, over the full product; it reverts as the library panics
    function Math.mulDiv(uint256 x, uint256 y, uint256 denominator) internal returns (uint256)
        => mulDivDownCVL(x, y, denominator);

    // SAFE: the same floor, one up on Ceil or Expand with a remainder; it reverts as the library and its checked add do
    function Math.mulDiv(uint256 x, uint256 y, uint256 denominator, Math.Rounding rounding) internal returns (uint256)
        => mulDivOzRoundingCVL(x, y, denominator, rounding);

    // SAFE: the ceiling of a over b, zero for a zero numerator; a zero divisor reverts, the panic of the library
    function Math.ceilDiv(uint256 a, uint256 b) internal returns (uint256) => ceilDivCVL(a, b);

    // SAFE: the smaller and the larger of two numbers, exactly; neither function reverts
    function Math.min(uint256 a, uint256 b) internal returns (uint256) => minCVL(a, b);
    function Math.max(uint256 a, uint256 b) internal returns (uint256) => maxCVL(a, b);

    // SAFE: the floor square root, exactly; the library never reverts
    function Math.sqrt(uint256 a) internal returns (uint256) => sqrtCVL(a);

    // SAFE: the high and low words of the full product, exactly; the library never reverts
    function Math.mul512(uint256 a, uint256 b) internal returns (uint256, uint256) => mul512CVL(a, b);
}

definition minMathint(mathint a, mathint b) returns mathint = a < b ? a : b;
definition maxMathint(mathint a, mathint b) returns mathint = a > b ? a : b;

// Calls the summaries of this file answered, so a sanity rule can show they reached the bytecode
persistent ghost mathint ghostMathHits;

// floor(x * y / z) over the full product; reverts on a zero denominator and on a quotient past 256 bits
function mulDivDownCVL(uint256 x, uint256 y, uint256 z) returns uint256 {
    return mulDivRoundingCVL(x, y, z, false);
}

// ceil(x * y / z) over the full product; reverts on a zero denominator and on a quotient past 256 bits
function mulDivUpCVL(uint256 x, uint256 y, uint256 z) returns uint256 {
    return mulDivRoundingCVL(x, y, z, true);
}

// x * y / denominator, one up when roundingUp and the division leaves a remainder; reverts where the quotient it
// returns does not exist in 256 bits
function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    mathint result = roundingUp && product % denominator != 0
        ? product / denominator + 1
        : product / denominator;
    if (result > max_uint256) {
        revert("mulDiv overflows 256 bits");
    }
    return require_uint256(result);
}

// Ceil (1) and Expand (3) round up, Floor (0) and Trunc (2) round down
function mulDivOzRoundingCVL(uint256 x, uint256 y, uint256 denominator, Math.Rounding rounding) returns uint256 {
    return mulDivRoundingCVL(x, y, denominator, to_mathint(rounding) == 1 || to_mathint(rounding) == 3);
}

// ceil(a / b), zero for a zero numerator; reverts on a zero divisor
function ceilDivCVL(uint256 a, uint256 b) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    if (b == 0) {
        revert("ceilDiv divides by zero");
    }
    if (a == 0) {
        return 0;
    }
    return require_uint256((to_mathint(a) - 1) / to_mathint(b) + 1);
}

function minCVL(uint256 x, uint256 y) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    if (to_mathint(x) <= to_mathint(y)) {
        return x;
    }
    return y;
}

function maxCVL(uint256 x, uint256 y) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    if (to_mathint(x) >= to_mathint(y)) {
        return x;
    }
    return y;
}

// floor(sqrt(x)), the value Math.sqrt returns
persistent ghost mapping(mathint => mathint) ghostSqrt {
    // SAFE: the axioms define the floor square root, the value the library returns.
    axiom forall mathint x. x >= 0 =>
        ghostSqrt[x] >= 0
        && ghostSqrt[x] * ghostSqrt[x] <= x
        && (ghostSqrt[x] + 1) * (ghostSqrt[x] + 1) > x;
    // SAFE: the floor square root of zero.
    axiom ghostSqrt[0] == 0;
}

function sqrtCVL(uint256 a) returns uint256 {
    ghostMathHits = ghostMathHits + 1;
    return require_uint256(ghostSqrt[to_mathint(a)]);
}

// The full product a * b as two words: high * 2^256 + low
function mul512CVL(uint256 a, uint256 b) returns (uint256, uint256) {
    ghostMathHits = ghostMathHits + 1;
    mathint product = to_mathint(a) * to_mathint(b);
    return (require_uint256(product / 2^256), require_uint256(product % 2^256));
}
