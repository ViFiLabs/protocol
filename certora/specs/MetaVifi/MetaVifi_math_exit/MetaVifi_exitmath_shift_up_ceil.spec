// ExitMath's rounded-up shift is the shifted value rounded up. Own file: its harness runs the patched copy alone.

methods {
    function shiftUp(uint256, uint256) external returns (uint256) envfree;
}

// --- high_level ---

// MV-HL-314: ExitMath's rounded-up shift is value over 2^shift rounded up, at any shift it takes.
// NOTE: The copy is the source with this one function made internal; the exit root's run files summarize it so.
// UNSAFE: a copy of ExitMath with _shiftUp made internal stands in for the library
rule hlMvShiftUpIsTheShiftedValueRoundedUp(uint256 value, uint256 shift) {
    mathint p = 2^shift;

    assert(to_mathint(shiftUp(value, shift)) == value / p + (value % p == 0 ? 0 : 1), "the shift rounds the value up");
}
