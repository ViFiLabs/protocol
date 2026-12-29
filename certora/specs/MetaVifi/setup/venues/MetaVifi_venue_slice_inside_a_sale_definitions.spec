// The start inside a sale, once its books are lowered and before its payout, for the examples of one payout.

import "MetaVifi_venue_slice_emptied_venue_start_definitions.spec";

// 10,000 USDC idle and two venues marked at the 260,000 and 180,000 USDC the Allocator deployed, on a real day.
// The caller gives the escrow and the vault's fees the sale leaves.
function setupMvInsideASale(env e, uint256 escrow, uint256 vaultFees) {
    setupMvVenueSlice(e);
    mvExampleVenueRows(e);
    mvBooksOnceASaleIsBooked(escrow, vaultFees);
    address token = _WaterfallMark.usdcToken();
    require(ERC20_ACCOUNT_BOUNDS(token, _WaterfallMark) && ERC20_ACCOUNT_BOUNDS(token, _AycVenueA)
        && ERC20_ACCOUNT_BOUNDS(token, _AycVenueB) && ERC20_ACCOUNT_BOUNDS(token, e.msg.sender),
        "SCOPE: the core, the two venues and the caller are four of the USDC's five holders");
    require(ghostERC20Balances128[token][_WaterfallMark] == 10000000000, "SCOPE: the core's idle USDC at 10,000");
    require(_WaterfallMark.watermarkOf(_AycVenueA) == 260000000000,
        "SCOPE: the first venue marked at the 260,000 USDC the Allocator deployed");
    mvSecondVenueRelayedPrice();
    mvEmptiedVenueAddresses(e);
    mvEmptiedVenueListings(e);
}
