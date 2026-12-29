// The refusal ghost of the refused leg rules and what the hook holds in escrow for an owner, leg by leg.

methods {
    // SAFE: dispatched onto the compiled hook the setup pins as ssammKey.hooks, the one contract with this view
    function _.pendingShares(address) external => DISPATCHER(true) UNRESOLVED;
}

// Whether a token refuses every move to an account: the account frozen or blocklisted, or the token paused.
// SAFE: free for each token and receiver, so a payout's legs are paid or refused in any mix.
persistent ghost mapping(address => mapping(address => bool)) ghostMsLegRefusesTo;

// Whether the FT is the first currency of the hook's pool key; the other leg is the rwaFiat.
definition MS_FT_IS_ZERO() returns bool = ghostSsPoolKeyCurrencyZero == ghostMvOneCurrencyFt;

// What the hook holds in escrow for the owner on the FT leg and on the rwaFiat leg, in either key order.
definition MS_FT_HELD(address owner) returns mathint =
    MS_FT_IS_ZERO() ? ghostSsEscrowZeroOf256[owner] : ghostSsEscrowOneOf256[owner];
definition MS_FIAT_HELD(address owner) returns mathint =
    MS_FT_IS_ZERO() ? ghostSsEscrowOneOf256[owner] : ghostSsEscrowZeroOf256[owner];

// The hook's escrow books as its own calls leave them, for one owner: what the hook holds for the owner is within each
// leg's total, and its claims cover that leg's reserve and escrow. The hook's own scene states both, the first as a sum
// over every owner; this one assumes them for an example.
function requireMsHookEscrowBooks(address owner) {
    require(ghostSsEscrowZeroOf256[owner] <= ghostSsEscrowTotalZero128
        && ghostSsEscrowOneOf256[owner] <= ghostSsEscrowTotalOne128,
        "UNSAFE: owner's escrow is within each leg's total, unproven past the ssAMMHook scene (SS-VS-25, SS-VS-26)");
    address pm = _ssAMMHook.poolManager();
    uint256 idZero = require_uint256(to_mathint(ghostSsPoolKeyCurrencyZero));
    uint256 idOne = require_uint256(to_mathint(ghostSsPoolKeyCurrencyOne));
    require(ghostERC6909Balances128[pm][_ssAMMHook][idZero] >= ghostSsReserveZero128 + ghostSsEscrowTotalZero128
        && ghostERC6909Balances128[pm][_ssAMMHook][idOne] >= ghostSsReserveOne128 + ghostSsEscrowTotalOne128,
        "UNSAFE: claims cover reserve and escrow, unproven past the ssAMMHook scene (SS-VS-07, SS-VS-08)");
}

// One owner's pending shares are part of the pool's pending total, as the hook's own calls leave them. A payout divides
// by the pool's share supply, so an owner with shares in a pool of none is a start no call leaves.
function requireMsHookPendingWithinTheTotal(address owner) {
    require(ghostSsPendingShares256[owner] <= ghostSsTotalPending256,
        "UNSAFE: owner's pending shares are within the total, unproven past the ssAMMHook scene (SS-VS-02)");
}

// The hook's pending books as its own calls leave them, for one owner; the hook's own scene states the first three. The
// supply is kept to the width of a reserve, so the example is a pool of a real size.
function requireMsHookPendingBooks(address owner) {
    requireMsHookPendingWithinTheTotal(owner);
    require(ghostSsPendingShares256[owner] != 0 <=> ghostSsUnlockAt256[owner] != 0,
        "UNSAFE: owner's pending shares carry a lock, unproven past the ssAMMHook scene (SS-VS-09)");
    require(ghostSsTotalShares256 == 0 => ghostSsTotalPending256 == 0,
        "UNSAFE: no pending shares without active ones, unproven past the ssAMMHook scene (SS-VS-04)");
    require(ghostSsTotalShares256 + ghostSsTotalPending256 <= max_uint128,
        "UNSAFE: the example's share supply fits 128 bits, the width of a reserve");
}

// The owner an example pays: a Guarantor's own account, apart from the keeper that calls, every contract of the scene
// and the precompiles' addresses.
function requireMsOwnerIsAGuarantorsAccount(env e, address owner) {
    require(owner != 0 && owner != e.msg.sender && owner != _MetaVifi && owner != _ssAMMHook
        && owner != _MetaVifi.poolManager() && owner != _HelperCVL && !AYC_VENUE_STAND_IN(owner)
        && owner != ghostSsPoolKeyCurrencyZero && owner != ghostSsPoolKeyCurrencyOne && owner != _MetaVifi.usdc()
        && owner != ghostMvOneCurrencyRt && to_mathint(owner) > 65535,
        "SCOPE: the example's owner is a Guarantor's own account, no contract of the scene");
}
