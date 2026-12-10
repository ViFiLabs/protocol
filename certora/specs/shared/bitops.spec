// Uniswap v4 delta packing answered by the exact relation of a word to its two int128 legs; bit layout not modelled.

import "delta_word.spec";

methods {
    // SAFE: the word is the two legs packed exactly as v4 packs them
    function _.toBalanceDelta(int128 amount0, int128 amount1) internal
        => toBalanceDeltaBitopsCVL(amount0, amount1) expect BalanceDeltaLibrary.BalanceDelta ALL;

    // SAFE: the word is the two legs packed exactly as v4 packs them
    function _.toBeforeSwapDelta(int128 deltaSpecified, int128 deltaUnspecified) internal
        => toBeforeSwapDeltaBitopsCVL(deltaSpecified, deltaUnspecified)
        expect BeforeSwapDeltaLibrary.BeforeSwapDelta ALL;

    // SAFE: the upper leg of the word, exactly
    function BalanceDeltaLibrary.amount0(BalanceDeltaLibrary.BalanceDelta balanceDelta) internal returns (int128)
        => balanceDeltaAmount0BitopsCVL(balanceDelta);

    // SAFE: the lower leg of the word, exactly
    function BalanceDeltaLibrary.amount1(BalanceDeltaLibrary.BalanceDelta balanceDelta) internal returns (int128)
        => balanceDeltaAmount1BitopsCVL(balanceDelta);

    // SAFE: the upper leg of the word, exactly
    function BeforeSwapDeltaLibrary.getSpecifiedDelta(BeforeSwapDeltaLibrary.BeforeSwapDelta delta) internal
        returns (int128)
        => beforeSwapSpecifiedBitopsCVL(delta);

    // SAFE: the lower leg of the word, exactly
    function BeforeSwapDeltaLibrary.getUnspecifiedDelta(BeforeSwapDeltaLibrary.BeforeSwapDelta delta) internal
        returns (int128)
        => beforeSwapUnspecifiedBitopsCVL(delta);
}

// Calls the summaries answered, so a sanity rule can show each one reached the bytecode
persistent ghost mathint ghostBitopsPackHits;
persistent ghost mathint ghostBitopsUnpackHits;

function toBalanceDeltaBitopsCVL(int128 amount0, int128 amount1) returns BalanceDeltaLibrary.BalanceDelta {
    ghostBitopsPackHits = ghostBitopsPackHits + 1;
    BalanceDeltaLibrary.BalanceDelta word;
    require(to_mathint(word) == DELTA_WORD_BITOPS(amount0, amount1),
        "SAFE: binds the word to the two int128 legs it packs");
    return word;
}

function toBeforeSwapDeltaBitopsCVL(int128 deltaSpecified, int128 deltaUnspecified)
    returns BeforeSwapDeltaLibrary.BeforeSwapDelta {
    ghostBitopsPackHits = ghostBitopsPackHits + 1;
    BeforeSwapDeltaLibrary.BeforeSwapDelta word;
    require(to_mathint(word) == DELTA_WORD_BITOPS(deltaSpecified, deltaUnspecified),
        "SAFE: binds the word to the two int128 legs it packs");
    return word;
}

function balanceDeltaAmount0BitopsCVL(BalanceDeltaLibrary.BalanceDelta balanceDelta) returns int128 {
    ghostBitopsUnpackHits = ghostBitopsUnpackHits + 1;
    int128 upper;
    int128 lower;
    require(to_mathint(balanceDelta) == DELTA_WORD_BITOPS(upper, lower),
        "SAFE: binds the two int128 legs to the pair the word packs");
    return upper;
}

function balanceDeltaAmount1BitopsCVL(BalanceDeltaLibrary.BalanceDelta balanceDelta) returns int128 {
    ghostBitopsUnpackHits = ghostBitopsUnpackHits + 1;
    int128 upper;
    int128 lower;
    require(to_mathint(balanceDelta) == DELTA_WORD_BITOPS(upper, lower),
        "SAFE: binds the two int128 legs to the pair the word packs");
    return lower;
}

function beforeSwapSpecifiedBitopsCVL(BeforeSwapDeltaLibrary.BeforeSwapDelta delta) returns int128 {
    ghostBitopsUnpackHits = ghostBitopsUnpackHits + 1;
    int128 upper;
    int128 lower;
    require(to_mathint(delta) == DELTA_WORD_BITOPS(upper, lower),
        "SAFE: binds the two int128 legs to the pair the word packs");
    return upper;
}

function beforeSwapUnspecifiedBitopsCVL(BeforeSwapDeltaLibrary.BeforeSwapDelta delta) returns int128 {
    ghostBitopsUnpackHits = ghostBitopsUnpackHits + 1;
    int128 upper;
    int128 lower;
    require(to_mathint(delta) == DELTA_WORD_BITOPS(upper, lower),
        "SAFE: binds the two int128 legs to the pair the word packs");
    return lower;
}
