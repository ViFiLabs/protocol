// The methods entries, definitions and helper functions of the MetaVifi LinkedssAMMHook properties spec,
// which imports this file.

methods {
    function ssAMMHookHarness.earnedSinceExt(address, uint256) external returns (uint256) envfree;
    function ssAMMHookHarness.rentIndexExt() external returns (uint256) envfree;
    function MetaVifiHarness.splitFeeOf(bytes32, uint256) external returns (uint256, uint256, uint256) envfree;
}

// The doors that may move a Guarantor's shares or rent rows, as the core names them.
definition MS_DEPOSIT(method f) returns bool =
    f.selector == sig:addLiquidity(bytes32, address, uint256, uint256, uint256).selector;
definition MS_REQUEST(method f) returns bool =
    f.selector == sig:requestRemoveLiquidity(bytes32, address, uint256).selector;
definition MS_PAYOUT(method f) returns bool =
    f.selector == sig:removeLiquidity(bytes32, address, uint256, uint256).selector;
definition MS_BOOK_CLOSURE(method f) returns bool =
    f.selector == sig:claimBook(bytes32, address).selector;
definition MS_RENT_CLAIM(method f) returns bool =
    f.selector == sig:claimRent(bytes32, address).selector;
definition MS_SWAP_DOOR(method f) returns bool =
    f.selector == sig:expansion(bytes32, int256, address, bytes).selector
    || f.selector == sig:contraction(bytes32, int256, address, bytes).selector;

// The conditions a Guarantor exit request through the core goes through on (MS-RV-02a), each with its own revert
// rule, and the pause that is the claim's case.
definition msPauseHolds(env e, bytes32 id) returns bool = e.block.timestamp < ghostMvPausedUntil256
    || (id == ghostMvCurrencyIdOne && e.block.timestamp < ghostMvOnePausedUntilOf256);
definition msCalledByTheKeeper(env e) returns bool = e.msg.sender == ghostMvKeeper;
definition msNoEtherSent(env e) returns bool = e.msg.value == 0;
definition msSharesWithinTheOwnersRow(address owner, uint256 shares) returns bool =
    shares > 0 && to_mathint(shares) <= ghostSsShares256[owner];

// The rent a holder can claim, in WAD dollars: what it has banked plus what its active shares earned since its debt
// was last re based, read through the hook's own code at the index the hook reads from the core.
function msClaimableRentWad(address h) returns mathint {
    return ghostSsRentPendingOf256[h] + _ssAMMHook.earnedSinceExt(h, _ssAMMHook.rentIndexExt());
}
