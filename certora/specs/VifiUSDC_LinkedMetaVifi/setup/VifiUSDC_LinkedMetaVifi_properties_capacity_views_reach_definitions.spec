// The venues' value the core's residual reads take, one answer for the whole rule.

persistent ghost uint128 ghostUmCapacityReachVenueValue128;

// The vpAMM position, parked books and exit value the core's NAV reads take, one answer per currency for the rule.
persistent ghost mapping(bytes32 => uint128) ghostUmCapacityReachNavPosition128;
persistent ghost mapping(bytes32 => uint128) ghostUmCapacityReachNavParked128;
persistent ghost mapping(bytes32 => uint256) ghostUmCapacityReachNavExitOwed256;

// The claim point: one controller whose only request is epoch 1, priced at one dollar for 1e18 shares, paid in full
// and unclaimed; the core's float of one dollar wholly reserved for it and held idle. Every pin is a require.
function umPinCapacityClaimPoint(env e, address receiver, address controller, address usdc) {
    uint64 epoch = 1;
    require(e.msg.sender == controller && controller != _VifiUSDC && controller != _MetaVifi
        && receiver != _VifiUSDC && receiver != _MetaVifi && receiver != 0,
        "SCOPE: the controller claims; it and the receiver outsiders");
    require(ghostVuEpochIndex64 == 2 && ghostVuSettlementEpoch64 == 2 && ghostVuOutstandingObligation256 == 1000000,
        "SCOPE: epoch 1 priced and paid in full, so epoch 2 is open and next to settle, a dollar outstanding");
    require(ghostVuEpochFulfilled[epoch] && ghostVuEpochObligation256[epoch] == 1000000
        && ghostVuEpochPaid256[epoch] == 1000000 && ghostVuEpochSharesRequested256[epoch] == 10^18,
        "SCOPE: epoch 1 owes a dollar for 1e18 shares, all paid");
    require(ghostVuRequested256[epoch][controller] == 10^18 && ghostVuClaimed256[epoch][controller] == 0
        && ghostVuEpochClaimedShares256[epoch] == 0 && ghostVuEpochDelivered256[epoch] == 0,
        "SCOPE: the controller asked the whole batch, none claimed");
    require(ghostVuControllerEpochsLength[controller] == 1 && ghostVuControllerEpochsElements[controller][0] == 1
        && ghostVuClaimHead256[controller] == 0,
        "SCOPE: epoch 1 the controller's one request, at its cursor");
    require(ghostMvPausedUntil256 == 0, "SCOPE: no pause ever set");
    require(ghostMvAU256 == 1000000 && ghostMvAResU256 == 1000000 && ghostMvTU256 == 0
        && ghostMvCurrencyIdsLength == 0 && ghostMvAycVenuesLength == 0,
        "SCOPE: a dollar of float, all reserved, nothing else booked");
    require(ghostERC20Balances128[usdc][_MetaVifi] == 1000000 && ghostERC20Balances128[usdc][_VifiUSDC] == 0,
        "SCOPE: the core holds the dollar idle, the vault none");
}
