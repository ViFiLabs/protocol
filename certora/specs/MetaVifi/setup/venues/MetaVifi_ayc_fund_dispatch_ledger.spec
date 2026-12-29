// AycLib's calls that the prover cannot resolve, caught as in the scenes' shared fund dispatch, and fund's reads of its
// USDC balance land on the stub at the USDC's address, which answers the token's ledger.

using AycUsdcBalanceStub as _AycUsdcStub;

methods {
    // SAFE: fund's three idle reads of its USDC balance land on the USDC's stub, which answers the token's ledger
    // UNSAFE: where no setup pins the venues to the stand-ins, another venue's pull writes nothing and answers freely
    unresolved external in AycLib._ => DISPATCH [
        _.valuationInUSDC(),
        _.priceUpdatedAt(),
        _.principal(),
        _.withdrawableNow(),
        _.withdrawExact(uint256,address),
        AycUsdcBalanceStub.balanceOf(address)
    ] default NONDET;

    // SAFE: the stub's balance of an account is the token ledger's, the answer every other USDC balance read gets
    function AycUsdcBalanceStub.balanceOf(address account) external returns (uint256)
        => balanceOfERC20CVL(calledContract, account);
}
