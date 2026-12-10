// Uniswap v4 TickMath: the tick's price as a monotone function in the library's range; exact values not modelled.

methods {
    // SAFE: a fixed function of the tick within the library's guarantees below; InvalidTick reverts as the library
    function TickMath.getSqrtPriceAtTick(int24 tick) internal returns (uint160) => getSqrtPriceAtTickCVL(tick);
}

// MIN_TICK, MAX_TICK, MIN_SQRT_PRICE and MAX_SQRT_PRICE of TickMath.sol, retyped: internal constants with no getter
definition MAX_TICK_TICKMATH() returns mathint = 887272;
definition MIN_SQRT_PRICE_TICKMATH() returns mathint = 4295128739;
definition MAX_SQRT_PRICE_TICKMATH() returns mathint = 1461446703485210103287273052203988822378723970342;

// The price one in Q64.96, the value the library returns at tick zero
definition Q96_TICKMATH() returns mathint = 2^96;

// Calls the summary answered, so a sanity rule can show it reached the bytecode
persistent ghost mathint ghostTickMathHits;

// The sqrt price of each tick, Q64.96
persistent ghost ghostSqrtPriceAtTick(int24) returns uint160 {
    // SAFE: every price the library returns lies between its price at MIN_TICK and its price at MAX_TICK.
    axiom forall int24 t. to_mathint(ghostSqrtPriceAtTick(t)) >= MIN_SQRT_PRICE_TICKMATH()
        && to_mathint(ghostSqrtPriceAtTick(t)) <= MAX_SQRT_PRICE_TICKMATH();
    // SAFE: the library's price strictly increases with the tick, a factor of about 1.00005 per tick
    axiom forall int24 t1. forall int24 t2. t1 < t2 => ghostSqrtPriceAtTick(t1) < ghostSqrtPriceAtTick(t2);
    // SAFE: at tick zero the library's product is exactly 2^128, which it rounds to exactly 2^96.
    axiom to_mathint(ghostSqrtPriceAtTick(0)) == Q96_TICKMATH();
}

function getSqrtPriceAtTickCVL(int24 tick) returns uint160 {
    ghostTickMathHits = ghostTickMathHits + 1;
    if (tick > MAX_TICK_TICKMATH() || tick < 0 - MAX_TICK_TICKMATH()) {
        revert("InvalidTick");
    }
    return ghostSqrtPriceAtTick(tick);
}
