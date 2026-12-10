// The helper of the MetaVifi LinkedssAMMHook wide rules spec, which imports this file.

// One of the core's four Guarantor doors, chosen by door, for the owner it names: a deposit of a FT and b fiat for at
// least c shares, a withdrawal request of a shares, a payout with minima a and b, or a book closure.
function msCallAGuarantorDoor(env e, uint8 door, bytes32 id, address owner, uint256 a, uint256 b, uint256 c) {
    if (door == 0) {
        _MetaVifi.addLiquidity(e, id, owner, a, b, c);
    } else if (door == 1) {
        _MetaVifi.requestRemoveLiquidity(e, id, owner, a);
    } else if (door == 2) {
        _MetaVifi.removeLiquidity(e, id, owner, a, b);
    } else {
        _MetaVifi.claimBook(e, id, owner);
    }
}
