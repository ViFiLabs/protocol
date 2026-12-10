// The methods entries of the ERC4626Adapter valid state run spec, which imports this file.

// The constructor's two calls reach the prover with neither callee nor selector, so the list below gives each its
// selector and the scene's models answer it at its own free callee.
methods {
    // UNSAFE: every call of the harness that reaches the prover without a selector is taken to be asset() or approve()
    unresolved external in ERC4626AdapterHarness._ => DISPATCH(optimistic=true) [
        ERC4626VenueCtorStub.asset(),
        ERC20TokenCtorStub.approve(address,uint256)
    ];

    // SAFE: never applied, since the vault model's _.asset() answers the call at its own callee
    function ERC4626VenueCtorStub._asset() internal returns (address) => ghostERC4626VenueAsset[calledContract];

    // SAFE: never applied, since the token model's _.approve() answers the call at its own callee
    function ERC20TokenCtorStub._approve(address spender, uint256 amount) internal returns (bool) with (env e)
        => approveERC20CVL(calledContract, e.msg.sender, spender, amount);
}
