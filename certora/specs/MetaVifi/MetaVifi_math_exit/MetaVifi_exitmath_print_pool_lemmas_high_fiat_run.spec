// Entry file for the print pool's two root-side lemmas on the higher fiat. Own file: that half of the fiat.

import "MetaVifi_exitmath_print_pool_lemmas.spec";

// The slice's mulDiv floor on exits whose fiat at 1e18 scale reaches 2^146: the fiat is the largest term, so the
// shift is 27 or more. _root calls mulDiv once, twice the fiat at 1e18 scale first.
override function mulDivDownCVL(uint256 x, uint256 y, uint256 z) returns uint256 {
    require(to_mathint(x) >= 2^147, "SCOPE: the half whose fiat at 1e18 scale reaches 2^146; its twin runs the rest");
    return mulDivRoundingCVL(x, y, z, false);
}

// NOTE: The two rules as written, over the exits whose fiat at 1e18 scale reaches 2^146 (89 million FT and up);
// with the twin's exits they cover every input.
use rule exitMathSizesUnderTwoWeiShortOfTheRootAtThePrintPool;
use rule exitMathSizesUnderOneWeiPastTheRootAtThePrintPool;
