// The hook's own answer on a Guarantor's waiting shares, which the core asks for at a payout and at a claim.

methods {
    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this view
    function _.pendingShares(address) external => DISPATCHER(true) UNRESOLVED;
}
