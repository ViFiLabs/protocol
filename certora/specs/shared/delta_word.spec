// Uniswap v4 delta word: the equation between one int256 word and its two int128 legs, and nothing else.

// The word of two int128 legs: the upper leg times 2^128 plus the lower leg read as an unsigned 128 bit number.
definition DELTA_WORD_BITOPS(mathint upper, mathint lower) returns mathint =
    upper * 2^128 + (lower >= 0 ? lower : lower + 2^128);
