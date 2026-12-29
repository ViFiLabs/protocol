// The mark's own principal read of a venue: a WaterfallLib call the prover cannot resolve, answered by the venue.

methods {
    // SAFE: the read lands on the stand-in at its address; the rules here claim only on a list of the two stand-ins
    unresolved external in WaterfallLib._ => DISPATCH [
        _.principal()
    ] default NONDET;
}
