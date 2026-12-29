// The theta clock slice's admitted start as the fixed clock holds it. Own file: the slice's admitted runs share it.

// The saved time below within the grace window the step takes: the core passes its one grace window to every step,
// and the fixed step saves at most that window.
function requireThetaClockStartAsHeld(uint256 grace) {
    require(_ThetaClock.belowFor() <= grace,
        "SAFE: the core passes its one immutable grace window to every step, which saves at most that window");
}
