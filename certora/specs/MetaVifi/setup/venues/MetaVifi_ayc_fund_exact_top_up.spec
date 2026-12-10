// The venue funding answered as an exact top-up: no friction, no revert of its own. Own file: only the payout twin runners import it.

// MetaVifi._makeDeliverable calls AycLib.fund when the core's idle USDC is short of a payout. The real call pulls
// from the venues until idle covers the amount, returns their rounding as friction, or reverts VenueCannotPay; with
// no venue listed it returns 0 at once with idle still short (fund's empty-registry return), and the payout's
// transfer then fails. Here it credits the core with the exact shortfall and returns 0.
// What it is sound for: an assert that a payout door refuses (a revert), and an assert that a door that does not
// revert pays nothing. The model drops only fund's own reverts, and with friction 0 _bookFriction returns at once,
// so it adds no revert the code lacks. The payout amount is fixed before fund runs (TerminationLib.claimFiat and
// claimRent), and the credit keeps every paying path (up to the token model's 128-bit balance bound, already
// tagged in shared/tokens/erc20.spec). A NONDET entry for fund (a free friction, no top-up) does not: with no
// top-up, the core's safeTransfer reaches the token model's balance require (safeTransferERC20CVL in
// shared/tokens/safe_erc20.spec) and the paying path is pruned; its free friction can also revert in _bookFriction
// where the code would not.
// What it is NOT sound for: a claim that a payout returns or pays (a witness here is a path with an exact venue
// top-up; read it against the real fund, first «is any venue listed?», before any booking), the friction booked
// against the float, and any post-state of the venues or of the token's total supply (the credit is a mint, not a
// venue withdrawal).
// No shipped spec imports this file.
methods {
    // UNSAFE: the venue funding is an exact top-up of the core's idle USDC, friction 0 and no revert; sound only for
    // a refusal assert or «no revert pays nothing», never for a payout witness or a post-state of the venues
    // The named parameters carry the Solidity names (AycLib.fund's signature), as the prover merges the two entries.
    function AycLib.fund(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address usdc,
        uint256 amount) external returns (uint256) => mvFundExactTopUpCVL(usdc, amount);
}

// The core's idle USDC is raised to amount when short, by a credit of the shortfall; friction 0.
function mvFundExactTopUpCVL(address usdc, uint256 amount) returns uint256 {
    uint256 idle = balanceOfERC20CVL(usdc, currentContract);
    if (idle < amount) {
        bool credited = mintERC20CVL(usdc, currentContract, assert_uint256(amount - idle));
    }
    return 0;
}
