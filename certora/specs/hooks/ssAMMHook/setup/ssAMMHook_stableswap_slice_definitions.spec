// The contract alias, methods entries, definitions and helper functions of the ssAMMHook stableswap slice spec,
// which imports this file.

using ssAMMMathHarness as _ssAMMMath;

methods {
    function _ssAMMMath.d(uint256, uint256, uint256) external returns (uint256) envfree;
    function _ssAMMMath.y(uint256, uint256, uint256) external returns (uint256) envfree;
}

// Bounded regime

// UNSAFE: reserves of at most 5 wei and an invariant of at most 10, the box where d and y settle in three steps
definition MAX_RESERVE_STABLESWAP_SLICE() returns mathint = 5;
definition MAX_INVARIANT_STABLESWAP_SLICE() returns mathint = 10;

// UNSAFE: the amplification below MAX_SSAMM_A of ViFiFactory.sol, which the factory checks on its parameter only
definition MAX_AMPLIFICATION_STABLESWAP_SLICE() returns mathint = 999999;

// The wei by which the invariant of two reserves may differ from the invariant of the same reserves swapped: one
// stop within one wei on each side of the root.
definition SS_SYMMETRY_SLACK() returns mathint = 2;

// The inputs of one d call inside the bounded regime.
function requireStableswapSliceD(uint256 x, uint256 y, uint256 a) {
    require(x <= MAX_RESERVE_STABLESWAP_SLICE() && y <= MAX_RESERVE_STABLESWAP_SLICE(),
        "UNSAFE: reserves of at most 5, the box in which d settles within the unrolled three steps");
    require(a <= MAX_AMPLIFICATION_STABLESWAP_SLICE(),
        "UNSAFE: amplification below MAX_SSAMM_A, checked by the factory on its parameter only");
}

// The inputs of one y call inside the bounded regime.
function requireStableswapSliceY(uint256 x, uint256 dInvariant, uint256 a) {
    require(dInvariant <= MAX_INVARIANT_STABLESWAP_SLICE(),
        "UNSAFE: an invariant of at most 10, the box in which y settles within the unrolled three steps");
    require(a <= MAX_AMPLIFICATION_STABLESWAP_SLICE(),
        "UNSAFE: amplification below MAX_SSAMM_A, checked by the factory on its parameter only");
}
