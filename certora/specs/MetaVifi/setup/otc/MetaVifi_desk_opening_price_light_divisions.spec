// The divisions of the purchase at the opening-price point, each with its exact quotient; one light run reads them.

// 2^96, v4's fixed point unit, and the pool's price as the start sets it.
definition MV_DESK_POINT_Q96() returns mathint = 79228162514264337593543950336;
definition MV_DESK_POINT_SQRT_PRICE() returns mathint = 645843177804368339026270910302;

// The rate as the start sets it, and the price the desk sells at: that rate and the opening premium.
definition MV_DESK_POINT_RATE() returns mathint = 1328999999999999999999;
definition MV_DESK_POINT_DESK_PRICE() returns mathint = 1395449999999999999998;

// The code asks for a times b over c, and q is its floor.
definition mvDeskPointFloor(mathint n, mathint m, mathint d, bool up, mathint a, mathint b, mathint c, mathint q)
    returns bool = !up && n == a && m == b && d == c && q * c <= a * b && (q + 1) * c > a * b;

// The code asks for a times b over c rounded up, and q is its ceiling.
definition mvDeskPointCeiling(mathint n, mathint m, mathint d, bool up, mathint a, mathint b, mathint c, mathint q)
    returns bool = up && n == a && m == b && d == c && q * c >= a * b && (q - 1) * c < a * b;

// The divisions that need no figure: a zero factor, or a factor equal to the divisor.
definition mvDeskPointPlainQuotient(mathint n, mathint m, mathint d) returns mathint =
    d <= 0 ? -1 : (n == 0 ? 0 : (m == d ? n : (n == d ? m : -1)));

// The pool's price, the protocol rate and the funding rate, which is one.
definition mvDeskPointPriceQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskPointFloor(n, m, d, up, MV_DESK_POINT_SQRT_PRICE(), MV_DESK_POINT_SQRT_PRICE(), MV_DESK_POINT_Q96(),
        5264711399072865233090995499826) ? 5264711399072865233090995499826
    : (mvDeskPointFloor(n, m, d, up, 5264711399072865233090995499826, 10^18, MV_DESK_POINT_Q96(),
        66449999999999999999) ? 66449999999999999999
    : (mvDeskPointFloor(n, m, d, up, 1329000 * 10^18, 10^18, 1000 * 10^18, 1329 * 10^18) ? 1329 * 10^18
    : (mvDeskPointFloor(n, m, d, up, 1329 * 10^18, 10^18, MV_DESK_POINT_RATE(), 10^18) ? 10^18
    : -1)));

// The books the registration built, and the parked fiat tokens the desk keeps back out of them.
definition mvDeskPointGenesisQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskPointFloor(n, m, d, up, 5 * 10^17, 10^23, 10^18, 5 * 10^22) ? 5 * 10^22
    : (mvDeskPointFloor(n, m, d, up, 5 * 10^22, 1329 * 10^18, 10^18, 66450000 * 10^18) ? 66450000 * 10^18
    : (mvDeskPointFloor(n, m, d, up, 6645 * 10^16, 5 * 10^22, 10^18, 3322500 * 10^18) ? 3322500 * 10^18
    : (mvDeskPointFloor(n, m, d, up, 10^17, 10^23, 10^18, 10^22) ? 10^22
    : (mvDeskPointFloor(n, m, d, up, 10^22, 139545 * 10^16, 10^18, 13954500 * 10^18) ? 13954500 * 10^18
    : (mvDeskPointFloor(n, m, d, up, 10^13, 49173000 * 10^18, 10^18, 49173 * 10^16) ? 49173 * 10^16
    : -1)))));

// The desk's part: what it can sell at its price, its fee and the fiat tokens it gives.
definition mvDeskPointDeskQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskPointFloor(n, m, d, up, 508268604550000000001, 10^18, MV_DESK_POINT_DESK_PRICE(),
        364232759719087032) ? 364232759719087032
    : (mvDeskPointFloor(n, m, d, up, 364232759719087032, 10^18, 998 * 10^15, 364962685089265563) ? 364962685089265563
    : (mvDeskPointCeiling(n, m, d, up, 364962, 2 * 10^15, 10^18, 730) ? 730
    : (mvDeskPointFloor(n, m, d, up, 364232 * 10^12, MV_DESK_POINT_DESK_PRICE(), 10^18,
        508267544399999999999) ? 508267544399999999999
    : -1)));

// The mint's fee and fiat tokens, for the part the desk leaves and for the whole dollar when it fills nothing.
definition mvDeskPointMintQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskPointCeiling(n, m, d, up, 635038, 2 * 10^15, 10^18, 1271) ? 1271
    : (mvDeskPointFloor(n, m, d, up, 633767 * 10^12, MV_DESK_POINT_RATE(), 10^18,
        842276342999999999999) ? 842276342999999999999
    : (mvDeskPointCeiling(n, m, d, up, 10^6, 2 * 10^15, 10^18, 2000) ? 2000
    : (mvDeskPointFloor(n, m, d, up, 998 * 10^15, MV_DESK_POINT_RATE(), 10^18,
        1326341999999999999999) ? 1326341999999999999999
    : -1)));

// The table's quotient for one division, or -1 when no entry fits it. An entry counts only when its own check holds.
function mvDeskPointTableQuotient(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns mathint
{
    mathint plain = mvDeskPointPlainQuotient(numerator, multiplier, denominator);
    mathint price = mvDeskPointPriceQuotient(numerator, multiplier, denominator, roundingUp);
    mathint genesis = mvDeskPointGenesisQuotient(numerator, multiplier, denominator, roundingUp);
    mathint desk = mvDeskPointDeskQuotient(numerator, multiplier, denominator, roundingUp);
    mathint minted = mvDeskPointMintQuotient(numerator, multiplier, denominator, roundingUp);
    return plain >= 0 ? plain : (price >= 0 ? price : (genesis >= 0 ? genesis : (desk >= 0 ? desk : minted)));
}
