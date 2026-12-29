// The raise answered without its code, for the yield mark's two refusals.

methods {
    // SAFE: both checks stand before the raise, and a raise that never refuses only makes a refusal harder to prove
    function MetaVifi._raise() internal returns (uint256, uint256) => NONDET;
}
