// The divisions of the desk's sale and way back in one block, each with its exact quotient; one light run reads them.

// 2^96, v4's fixed point unit, the pool's price and its liquidity, as the start sets them.
definition MV_DESK_TRIP_Q96() returns mathint = 79228162514264337593543950336;
definition MV_DESK_TRIP_SQRT_PRICE() returns mathint = 645843177804368339026270910302;
definition MV_DESK_TRIP_LIQUIDITY() returns mathint = 407584347098855110096319;

// The two full-range prices, the lower and the upper.
definition MV_DESK_TRIP_SQRT_LOWER() returns mathint = 4306310044;
definition MV_DESK_TRIP_SQRT_UPPER() returns mathint = 1457652066949847389969617340386294118487833376468;

// The price of both trades: the rate and the pool's premium, which rounds one unit down.
definition MV_DESK_TRIP_PRICE() returns mathint = 1395449999999999999999;

// The code asks for a times b over c, and q is its floor.
definition mvDeskTripFloor(mathint n, mathint m, mathint d, bool up, mathint a, mathint b, mathint c, mathint q)
    returns bool = !up && n == a && m == b && d == c && q * c <= a * b && (q + 1) * c > a * b;

// The code asks for a times b over c rounded up, and q is its ceiling.
definition mvDeskTripCeiling(mathint n, mathint m, mathint d, bool up, mathint a, mathint b, mathint c, mathint q)
    returns bool = up && n == a && m == b && d == c && q * c >= a * b && (q - 1) * c < a * b;

// The divisions that need no figure: a zero factor, or a factor equal to the divisor.
definition mvDeskTripPlainQuotient(mathint n, mathint m, mathint d) returns mathint =
    d <= 0 ? -1 : (n == 0 || m == 0 ? 0 : (m == d ? n : (n == d ? m : -1)));

// The pool's price, the protocol rate and the least street price at which the desk buys back.
definition mvDeskTripPriceQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskTripFloor(n, m, d, up, MV_DESK_TRIP_SQRT_PRICE(), MV_DESK_TRIP_SQRT_PRICE(), MV_DESK_TRIP_Q96(),
        5264711399072865233090995499826) ? 5264711399072865233090995499826
    : (mvDeskTripFloor(n, m, d, up, 5264711399072865233090995499826, 10^18, MV_DESK_TRIP_Q96(),
        66449999999999999999) ? 66449999999999999999
    : (mvDeskTripFloor(n, m, d, up, 66450000 * 10^18, 10^18, 50000 * 10^18, 1329 * 10^18) ? 1329 * 10^18
    : (mvDeskTripCeiling(n, m, d, up, MV_DESK_TRIP_PRICE(), 998 * 10^15, 10^18, 13926591 * 10^14) ? 13926591 * 10^14
    : -1)));

// The pool's two tokens and its curve, and the cap on the desk's effect before each trade.
definition mvDeskTripPoolQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskTripFloor(n, m, d, up, MV_DESK_TRIP_LIQUIDITY() * MV_DESK_TRIP_Q96(),
        MV_DESK_TRIP_SQRT_UPPER() - MV_DESK_TRIP_SQRT_PRICE(), MV_DESK_TRIP_SQRT_UPPER(),
        32292158890218416937221102342089696605098448919533534) ? 32292158890218416937221102342089696605098448919533534
    : (mvDeskTripFloor(n, m, d, up, MV_DESK_TRIP_LIQUIDITY(), MV_DESK_TRIP_SQRT_PRICE() - MV_DESK_TRIP_SQRT_LOWER(),
        MV_DESK_TRIP_Q96(), 3322499999999999999999995) ? 3322499999999999999999995
    : (mvDeskTripFloor(n, m, d, up, MV_DESK_TRIP_LIQUIDITY(), MV_DESK_TRIP_Q96(), MV_DESK_TRIP_SQRT_PRICE(),
        50000000000000000000333) ? 50000000000000000000333
    : (mvDeskTripFloor(n, m, d, up, MV_DESK_TRIP_LIQUIDITY(), MV_DESK_TRIP_SQRT_PRICE(), MV_DESK_TRIP_Q96(),
        3322500000000000000022149) ? 3322500000000000000022149
    : (mvDeskTripFloor(n, m, d, up, 997615966321, 5, 10000, 498807983) ? 498807983
    : (mvDeskTripFloor(n, m, d, up, 997645329005, 5, 10000, 498822664) ? 498822664
    : -1)))));

// The books the registration built, and the parked fiat tokens the desk keeps back out of them.
definition mvDeskTripGenesisQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskTripFloor(n, m, d, up, 5 * 10^17, 10^23, 10^18, 5 * 10^22) ? 5 * 10^22
    : (mvDeskTripFloor(n, m, d, up, 5 * 10^22, 1329 * 10^18, 10^18, 66450000 * 10^18) ? 66450000 * 10^18
    : (mvDeskTripFloor(n, m, d, up, 6645 * 10^16, 5 * 10^22, 10^18, 3322500 * 10^18) ? 3322500 * 10^18
    : (mvDeskTripFloor(n, m, d, up, 10^17, 10^23, 10^18, 10^22) ? 10^22
    : (mvDeskTripFloor(n, m, d, up, 10^22, 139545 * 10^16, 10^18, 13954500 * 10^18) ? 13954500 * 10^18
    : (mvDeskTripFloor(n, m, d, up, 5 * 10^17, 49173000 * 10^18, 10^18, 24586500 * 10^18) ? 24586500 * 10^18
    : -1)))));

// The sale: what the desk can sell at its price, its fee and the fiat tokens it gives.
definition mvDeskTripSaleQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskTripFloor(n, m, d, up, 24586499998604550000000005, 10^18, MV_DESK_TRIP_PRICE(),
        17619047618047619047631) ? 17619047618047619047631
    : (mvDeskTripFloor(n, m, d, up, 17619047618047619047631, 10^18, 998 * 10^15,
        17654356330709037121874) ? 17654356330709037121874
    : (mvDeskTripCeiling(n, m, d, up, 10^9, 2 * 10^15, 10^18, 2000000) ? 2000000
    : (mvDeskTripFloor(n, m, d, up, 998 * 10^18, MV_DESK_TRIP_PRICE(), 10^18, MV_DESK_TRIP_FIAT()) ? MV_DESK_TRIP_FIAT()
    : -1)));

// The way back: what the hub can buy, the USDC for all the fiat tokens and the fee on it.
definition mvDeskTripWayBackQuotient(mathint n, mathint m, mathint d, bool up) returns mathint =
    mvDeskTripFloor(n, m, d, up, MV_DESK_TRIP_PRICE(), 998 * 10^6, 10^6, MV_DESK_TRIP_FIAT()) ? MV_DESK_TRIP_FIAT()
    : (mvDeskTripFloor(n, m, d, up, MV_DESK_TRIP_FIAT(), 10^18, MV_DESK_TRIP_PRICE(), 998 * 10^18) ? 998 * 10^18
    : (mvDeskTripCeiling(n, m, d, up, 998 * 10^6, 2 * 10^15, 10^18, 1996000) ? 1996000
    : -1));

// The table's quotient for one division, or -1 when no entry fits it. An entry counts only when its own check holds.
function mvDeskTripTableQuotient(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns mathint
{
    mathint plain = mvDeskTripPlainQuotient(numerator, multiplier, denominator);
    mathint price = mvDeskTripPriceQuotient(numerator, multiplier, denominator, roundingUp);
    mathint pool = mvDeskTripPoolQuotient(numerator, multiplier, denominator, roundingUp);
    mathint genesis = mvDeskTripGenesisQuotient(numerator, multiplier, denominator, roundingUp);
    mathint sale = mvDeskTripSaleQuotient(numerator, multiplier, denominator, roundingUp);
    mathint wayBack = mvDeskTripWayBackQuotient(numerator, multiplier, denominator, roundingUp);
    return plain >= 0 ? plain : (price >= 0 ? price : (pool >= 0 ? pool
        : (genesis >= 0 ? genesis : (sale >= 0 ? sale : wayBack))));
}
