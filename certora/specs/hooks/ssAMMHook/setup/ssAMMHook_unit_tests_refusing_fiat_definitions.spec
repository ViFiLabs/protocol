// Whether a token refuses every move to an account: the account frozen or blacklisted, or the token paused. Free in
// the initial state; each rule below reads it for the owner's two legs.

persistent ghost mapping(address => mapping(address => bool)) ghostSsLegRefusesTo;

// The pool key's FT leg; the other leg is the rwaFiat, and the hook itself cannot tell which is which.
function ssFtLeg(bool fiatIsZero) returns address {
    return fiatIsZero ? ghostSsPoolKeyCurrencyOne : ghostSsPoolKeyCurrencyZero;
}

// The pool key's rwaFiat leg.
function ssFiatLeg(bool fiatIsZero) returns address {
    return fiatIsZero ? ghostSsPoolKeyCurrencyZero : ghostSsPoolKeyCurrencyOne;
}

// A reserve's slice for `burnt` shares, floored against the whole share supply, as _getAmountOut takes it.
function ssSliceOf(mathint reserve, mathint burnt) returns mathint {
    mathint supply = SS_SHARE_SUPPLY();
    return supply == 0 ? 0 : reserve * burnt / supply;
}

// The FT slice and the rwaFiat slice of `burnt` shares, in that order.
function ssLegSlices(bool fiatIsZero, mathint burnt) returns (mathint, mathint) {
    mathint ftReserve = fiatIsZero ? ghostSsReserveOne128 : ghostSsReserveZero128;
    mathint fiatReserve = fiatIsZero ? ghostSsReserveZero128 : ghostSsReserveOne128;
    return (ssSliceOf(ftReserve, burnt), ssSliceOf(fiatReserve, burnt));
}

// Both slices move a token and fit the int128 cast _moveLegs makes of each.
definition SS_BOTH_SLICES_MOVE(mathint ftSlice, mathint fiatSlice) returns bool =
    ftSlice > 0 && ftSlice <= 2^127 - 1 && fiatSlice > 0 && fiatSlice <= 2^127 - 1;

// The owner a payout reaches is a Guarantor's own account, neither the PoolManager nor this hook.
function ssAGuarantorsOwnAccount(address owner) returns bool {
    return owner != 0 && owner != _ssAMMHook && owner != _ssAMMHook.poolManager();
}

// The ripe exit's own antecedent: the core pays the owner its salt names for pending shares past their lock, the
// deadline ahead, no minimums, the share supply within 256 bits.
function ssRipePayout(env e, address owner, BaseCustomAccounting.RemoveLiquidityParams params) returns bool {
    return e.msg.sender == ghostSsCore && e.msg.value == 0 && params.userInputSalt == to_bytes32(owner)
        && ghostSsPendingShares256[owner] > 0 && e.block.timestamp >= ghostSsUnlockAt256[owner]
        && params.deadline >= e.block.timestamp && params.amount0Min == 0 && params.amount1Min == 0
        && SS_SHARE_SUPPLY() <= max_uint256;
}

// claimBook's own revert sites before its payout, each kept away: the core's call with no value, a core apart from
// the scene's helper contract, the share supply, the rent checkpoint's quotient and the pending rent it banks.
function ssBookClaimFits(env e, address owner) returns bool {
    mathint index = ghostMvCvlRentIndex256[ghostSsCurrencyId];
    return e.msg.sender == ghostSsCore && e.msg.value == 0 && ghostSsCore != _HelperCVL
        && SS_SHARE_SUPPLY() <= max_uint256 && ghostSsShares256[owner] * index / WAD_SS_CVL() <= max_uint256
        && ghostSsRentPendingOf256[owner] + ssEarnedSince(owner, index) <= max_uint256;
}
