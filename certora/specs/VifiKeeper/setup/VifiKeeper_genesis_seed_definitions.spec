// The payload lengths the prover can search: a 32 byte currency name and a 65 byte signature.
function vkRequireShortPayload(ViFiFactory.CurrencyParams p, VifiKeeper.IssuerPermit permit) {
    // PROVER: a free length name rides three symbolic ABI copies and a hash, where the witness search stalls.
    require(p.currencyName.length == 32, "UNSAFE: a 32 byte currency name, which reaches only the witness hash");
    // PROVER: a free length signature rides the same three ABI copies.
    require(permit.signature.length == 65, "UNSAFE: a 65 byte signature, which reaches only the Permit2 call");
}
