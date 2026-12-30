// The entries of the proxied core's upgrade surface that leave the scene of MetaVifiRaiseHarness: no rule covers an
// upgrade.

methods {
    // SAFE: the deploy script runs it once, inside the proxy's construction, and the initializer modifier refuses every
    // later call; the harness's constructor writes the ramp it would write
    function MetaVifiRaiseHarness.initialize(DataTypes.RampParams) external => NONDET DELETE;
    // UNSAFE: an upgrade replaces the code and can write any slot; we lose every state an upgrade can leave, so no
    // rule or invariant of this scene says anything about one
    function MetaVifiRaiseHarness.upgradeToAndCall(address, bytes) external => NONDET DELETE;
    // SAFE: a view over any slot, so leaving it out drops no state; a caller gets a free word where the code returns
    // the slot, such as the lens's desk view, so no witness may rest on such a read
    function MetaVifiRaiseHarness.extsload(bytes32) external returns (bytes32) => NONDET DELETE;
}
