// AycLib's calls that the prover cannot resolve (all of fund's, whose raw withdrawal call defeats the call analysis)
// land on the scene's venue stand-ins by selector; any other unresolved call runs NONDET and writes nothing.

methods {
    // UNSAFE: fund's three idle reads of its USDC balance answer freely, apart from the token's ledger
    // UNSAFE: where no setup pins the venues to the stand-ins, another venue's pull writes nothing and answers freely
    unresolved external in AycLib._ => DISPATCH [
        _.valuationInUSDC(),
        _.withdrawableNow(),
        _.withdrawExact(uint256,address)
    ] default NONDET;
}
