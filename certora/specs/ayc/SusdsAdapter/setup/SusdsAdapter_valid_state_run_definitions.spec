// The methods entries of the SusdsAdapter valid state run spec, which imports this file.

// The constructor's two approvals, of USDC and of sUSDS, reach the prover with neither callee nor selector, so the list
// below gives them their selector and the scene's token model answers each at its own free callee.
methods {
    // UNSAFE: every call of the harness that reaches the prover without a selector is taken to be approve()
    unresolved external in SusdsAdapterHarness._ => DISPATCH(optimistic=true) [
        ERC20TokenCtorStub.approve(address,uint256)
    ];

    // SAFE: never applied, since the token model's _.approve() answers the call at its own callee
    function ERC20TokenCtorStub._approve(address spender, uint256 amount) internal returns (bool) with (env e)
        => approveERC20CVL(calledContract, e.msg.sender, spender, amount);
}
