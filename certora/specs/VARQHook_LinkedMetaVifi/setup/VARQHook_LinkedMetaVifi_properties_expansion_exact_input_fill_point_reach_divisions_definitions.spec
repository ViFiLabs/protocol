// Every division of the reach's one swap, answered from a table: the start fixes each value, so each has one quotient.
// An entry counts only when its quotient is the exact one, checked here, so a wrong figure can only lose the witness.

import "VARQHook_LinkedMetaVifi_properties_expansion_exact_input_fill_point_reach_definitions.spec";

// 2^96, v4's fixed point unit.
definition QM_FILL_Q96() returns mathint = 79228162514264337593543950336;

// The pool's price and liquidity at the start, and the upper full-range price, as qmFillReachPools sets them.
definition QM_FILL_SQRT_PRICE() returns mathint = 645843177804368339026270910302;
definition QM_FILL_LIQUIDITY() returns mathint = 8151686941977102201872;
definition QM_FILL_UPPER_PRICE() returns mathint = 1457652066949847389969617340386294118487833376468;

// The price the desk sells at: the street price, one unit under 1395.45 fiat tokens per redemption token.
definition QM_FILL_STREET_PRICE() returns mathint = 1395449999999999999999;

// The code asks for a times b over c, and q is its floor.
definition qmFillFloor(mathint n, mathint m, mathint d, bool up, mathint a, mathint b, mathint c, mathint q)
    returns bool = !up && n == a && m == b && d == c && q * c <= a * b && (q + 1) * c > a * b;

// The code asks for a times b over c rounded up, and q is its ceiling.
definition qmFillCeiling(mathint n, mathint m, mathint d, bool up, mathint a, mathint b, mathint c, mathint q)
    returns bool = up && n == a && m == b && d == c && q * c >= a * b && (q - 1) * c < a * b;

// The genesis books, which the desk recomputes to find a floor that is 0 here.
definition qmFillGenesisQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    qmFillFloor(n, m, d, up, 5 * 10^17, 10^23, 10^18, 5 * 10^22) ? 5 * 10^22
    : (qmFillFloor(n, m, d, up, 5 * 10^22, 1329 * 10^18, 10^18, 66450000 * 10^18) ? 66450000 * 10^18
    : (qmFillFloor(n, m, d, up, 6645 * 10^16, 5 * 10^22, 10^18, 3322500 * 10^18) ? 3322500 * 10^18
    : (qmFillFloor(n, m, d, up, 10^17, 10^23, 10^18, 10^22) ? 10^22
    : (qmFillFloor(n, m, d, up, 10^22, 139545 * 10^16, 10^18, 13954500 * 10^18) ? 13954500 * 10^18
    : -1))));

// The pool's price and the two legs and curve sides of the core's position.
definition qmFillPoolQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    qmFillFloor(n, m, d, up, QM_FILL_SQRT_PRICE(), QM_FILL_SQRT_PRICE(), QM_FILL_Q96(),
        5264711399072865233090995499826) ? 5264711399072865233090995499826
    : (qmFillFloor(n, m, d, up, 5264711399072865233090995499826, 10^18, QM_FILL_Q96(),
        66449999999999999999) ? 66449999999999999999
    : (qmFillFloor(n, m, d, up, QM_FILL_LIQUIDITY() * QM_FILL_Q96(), QM_FILL_UPPER_PRICE() - QM_FILL_SQRT_PRICE(),
        QM_FILL_UPPER_PRICE(), 645843177804368338740113619364268237425540997106859)
        ? 645843177804368338740113619364268237425540997106859
    : (qmFillFloor(n, m, d, up, QM_FILL_LIQUIDITY(), QM_FILL_SQRT_PRICE() - 4306310044, QM_FILL_Q96(),
        66449999999999999999556) ? 66449999999999999999556
    : (qmFillFloor(n, m, d, up, QM_FILL_LIQUIDITY(), QM_FILL_Q96(), QM_FILL_SQRT_PRICE(),
        999999999999999999999) ? 999999999999999999999
    : (qmFillFloor(n, m, d, up, QM_FILL_LIQUIDITY(), QM_FILL_SQRT_PRICE(), QM_FILL_Q96(),
        66449999999999999999999) ? 66449999999999999999999
    : -1)))));

// The protocol rate, the desk's cap, its fee and its fiat tokens, then the minted part's fee and fiat tokens.
definition qmFillDeskQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    qmFillFloor(n, m, d, up, 1329000 * 10^18, 10^18, 1000 * 10^18, 1329 * 10^18) ? 1329 * 10^18
    : (qmFillFloor(n, m, d, up, 999998604550000000001, 10^18, QM_FILL_STREET_PRICE(),
        716613712100039413) ? 716613712100039413
    : (qmFillFloor(n, m, d, up, 716613712100039413, 10^18, 998 * 10^15, 718049811723486385) ? 718049811723486385
    : (qmFillCeiling(n, m, d, up, 718049, 2 * 10^15, 10^18, 1437) ? 1437
    : (qmFillFloor(n, m, d, up, 716612 * 10^12, QM_FILL_STREET_PRICE(), 10^18,
        999996215399999999999) ? 999996215399999999999
    : (qmFillCeiling(n, m, d, up, 281951, 2 * 10^15, 10^18, 564) ? 564
    : (qmFillFloor(n, m, d, up, 281387 * 10^12, 1329 * 10^18, 10^18, 373963323 * 10^12) ? 373963323 * 10^12
    : -1))))));

// The divisions that need no figure: a zero factor, a factor equal to the divisor, and the desk's 5 over 10,000 cap.
definition qmFillPlainQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    d <= 0 ? -1
    : (n == 0 ? 0
    : (m == d ? n
    : (n == d ? m
    : (!up && m == 5 && d == 10000 ? n * 5 / 10000
    : -1))));

// The table's answer to one division; a division outside the table ends the path.
function qmFillTableQuotient(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    mathint plain = qmFillPlainQuotient(numerator, multiplier, denominator, roundingUp);
    mathint desk = qmFillDeskQuotient(numerator, multiplier, denominator, roundingUp);
    mathint pool = qmFillPoolQuotient(numerator, multiplier, denominator, roundingUp);
    mathint genesis = qmFillGenesisQuotient(numerator, multiplier, denominator, roundingUp);
    mathint quotient = plain >= 0 ? plain : (desk >= 0 ? desk : (pool >= 0 ? pool : genesis));
    require(quotient >= 0, "SCOPE: the divisions this one swap makes, each with its exact quotient");
    return require_uint256(quotient);
}
