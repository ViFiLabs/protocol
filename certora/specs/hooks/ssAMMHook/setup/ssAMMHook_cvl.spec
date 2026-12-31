// The ssAMM hook as the core reaches it, for a scene that compiles no ssAMMHook; one book per hook address.

import "../../../shared/tokens/erc20.spec";
import "../../../shared/delta_word.spec";
import "../../../shared/libraries/ssAMMMath.spec";

methods {
    // One entry for every hook the core asks for its key, the VARQ hook included: each answers from its own row.
    function _.poolKey() external
        => ssPoolKeyCVL(calledContract) expect MetaVifiHarness.PoolKey UNRESOLVED;

    function _.totalShares() external
        => require_uint256(ghostSsCvlTotalShares256[calledContract]) expect uint256 UNRESOLVED;

    function _.shares(address owner) external
        => require_uint256(ghostSsCvlShares256[calledContract][owner]) expect uint256 UNRESOLVED;

    function _.pendingShares(address owner) external
        => require_uint256(ghostSsCvlPendingShares256[calledContract][owner]) expect uint256 UNRESOLVED;

    function _.reserves() external
        => ssReservesCVL(calledContract) expect (uint256, uint256) UNRESOLVED;

    function _.wadScales() external
        => ssWadScalesCVL(calledContract) expect (uint256, uint256) UNRESOLVED;

    // SAFE: the hook's amplification, stored by initialize alone, one fixed value per hook
    function _.amplification() external
        => require_uint64(ghostSsCvlAmplification256[calledContract]) expect uint64 UNRESOLVED;

    // The core's theta read. SAFE: invariantD is readD of the two booked reserves scaled to WAD at the hook's
    // amplification; the solve is the ssAMMMath model, as when the core made that read itself
    function _.invariantD() external => ssInvariantDCVL(calledContract) expect uint256 UNRESOLVED;

    // UNSAFE: drops NoLiquidityToAdd and InsufficientInitialLiquidity; a deposit mints a free share count (INV-S11 off)
    function _.addLiquidity(BaseCustomAccounting.AddLiquidityParams params) external with (env e)
        => ssAddLiquidityCVL(calledContract, e.msg.sender, params) expect int256 UNRESOLVED;

    // UNSAFE: drops the InsufficientShares refusal of a zero amount, which then moves nothing and restarts the lock
    function _.requestRemoveLiquidity(address owner, uint256 sharesOut) external with (env e)
        => ssRequestRemoveLiquidityCVL(calledContract, e.msg.sender, e.block.timestamp, owner, sharesOut)
        expect uint256 UNRESOLVED;

    // UNSAFE: drops CommitmentLocked, TooMuchSlippage and InsufficientShares of an empty row; the slice leaves at once
    function _.removeLiquidity(BaseCustomAccounting.RemoveLiquidityParams params) external with (env e)
        => ssRemoveLiquidityCVL(calledContract, e.msg.sender, params) expect int256 UNRESOLVED;

    // UNSAFE: drops the InsufficientShares refusal of an owner holding nothing, who is paid nothing
    function _.claimBook(address owner) external with (env e)
        => ssClaimBookCVL(calledContract, e.msg.sender, owner) expect (uint256, uint256) UNRESOLVED;

    function _.claimEscrow(address owner) external with (env e)
        => ssClaimEscrowCVL(calledContract, e.msg.sender, owner) expect (uint256, uint256) UNRESOLVED;

    function _.sweep(address to0, address to1) external with (env e)
        => ssSweepCVL(calledContract, e.msg.sender, to0, to1) expect (uint256, uint256) UNRESOLVED;

    function _.settleRent(address holder) external with (env e)
        => ssSettleRentCVL(calledContract, e.msg.sender, holder) expect uint256 UNRESOLVED;
}

definition SS_CVL_MINIMUM_LIQUIDITY() returns mathint = 1000;
definition SS_CVL_MIN_COMMITMENT_LOCK() returns mathint = 86400;
definition SS_CVL_MAX_INT128() returns mathint = 170141183460469231731687303715884105727;

// The scale wadScale freezes for a leg of `decimals` decimals, at most 18: ten to the power 18 minus decimals.
definition SS_CVL_SCALE_OF(mathint decimals, mathint scale) returns bool =
    (decimals == 18 && scale == 1) || (decimals == 17 && scale == 10) || (decimals == 16 && scale == 10^2)
    || (decimals == 15 && scale == 10^3) || (decimals == 14 && scale == 10^4) || (decimals == 13 && scale == 10^5)
    || (decimals == 12 && scale == 10^6) || (decimals == 11 && scale == 10^7) || (decimals == 10 && scale == 10^8)
    || (decimals == 9 && scale == 10^9) || (decimals == 8 && scale == 10^10) || (decimals == 7 && scale == 10^11)
    || (decimals == 6 && scale == 10^12) || (decimals == 5 && scale == 10^13) || (decimals == 4 && scale == 10^14)
    || (decimals == 3 && scale == 10^15) || (decimals == 2 && scale == 10^16) || (decimals == 1 && scale == 10^17)
    || (decimals == 0 && scale == 10^18);

// Declared by both attachments of the hook, so this model and the real hook's floor cannot meet in one scene.
persistent ghost bool ghostSsModeMarker;

// The core the hook was bound to, the only caller its liquidity doors and settleRent admit.
persistent ghost mapping(address => address) ghostSsCvlCore {
    init_state axiom forall address h. ghostSsCvlCore[h] == 0;
}

persistent ghost mapping(address => address) ghostSsCvlKeyCurrency0 {
    init_state axiom forall address h. ghostSsCvlKeyCurrency0[h] == 0;
}

persistent ghost mapping(address => address) ghostSsCvlKeyCurrency1 {
    init_state axiom forall address h. ghostSsCvlKeyCurrency1[h] == 0;
}

persistent ghost mapping(address => mathint) ghostSsCvlKeyFee24 {
    init_state axiom forall address h. ghostSsCvlKeyFee24[h] == 0;
    // SAFE: the width of the key's uint24 fee
    axiom forall address h. ghostSsCvlKeyFee24[h] >= 0 && ghostSsCvlKeyFee24[h] <= max_uint24;
}

persistent ghost mapping(address => mathint) ghostSsCvlKeyTickSpacing24 {
    init_state axiom forall address h. ghostSsCvlKeyTickSpacing24[h] == 0;
    // SAFE: the width of the key's int24 tick spacing
    axiom forall address h. ghostSsCvlKeyTickSpacing24[h] >= -8388608 && ghostSsCvlKeyTickSpacing24[h] <= 8388607;
}

persistent ghost mapping(address => address) ghostSsCvlKeyHooks {
    init_state axiom forall address h. ghostSsCvlKeyHooks[h] == 0;
}

persistent ghost mapping(address => mapping(address => mathint)) ghostSsCvlShares256 {
    init_state axiom forall address h. forall address o. ghostSsCvlShares256[h][o] == 0;
    // SAFE: the width of the uint256 share row
    axiom forall address h. forall address o.
        ghostSsCvlShares256[h][o] >= 0 && ghostSsCvlShares256[h][o] <= max_uint256;
}

persistent ghost mapping(address => mapping(address => mathint)) ghostSsCvlPendingShares256 {
    init_state axiom forall address h. forall address o. ghostSsCvlPendingShares256[h][o] == 0;
    // SAFE: the width of the uint256 pending row
    axiom forall address h. forall address o.
        ghostSsCvlPendingShares256[h][o] >= 0 && ghostSsCvlPendingShares256[h][o] <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostSsCvlTotalShares256 {
    init_state axiom forall address h. ghostSsCvlTotalShares256[h] == 0;
    // SAFE: the width of the uint256 active total
    axiom forall address h. ghostSsCvlTotalShares256[h] >= 0 && ghostSsCvlTotalShares256[h] <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostSsCvlTotalPending256 {
    init_state axiom forall address h. ghostSsCvlTotalPending256[h] == 0;
    // SAFE: the width of the uint256 pending total
    axiom forall address h. ghostSsCvlTotalPending256[h] >= 0 && ghostSsCvlTotalPending256[h] <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostSsCvlReserve0128 {
    init_state axiom forall address h. ghostSsCvlReserve0128[h] == 0;
    // SAFE: the width of the uint128 reserve
    axiom forall address h. ghostSsCvlReserve0128[h] >= 0 && ghostSsCvlReserve0128[h] <= max_uint128;
}

persistent ghost mapping(address => mathint) ghostSsCvlReserve1128 {
    init_state axiom forall address h. ghostSsCvlReserve1128[h] == 0;
    // SAFE: the width of the uint128 reserve
    axiom forall address h. ghostSsCvlReserve1128[h] >= 0 && ghostSsCvlReserve1128[h] <= max_uint128;
}

persistent ghost mapping(address => mathint) ghostSsCvlWadScale064 {
    init_state axiom forall address h. ghostSsCvlWadScale064[h] == 0;
    // SAFE: the width of the uint64 scale
    axiom forall address h. ghostSsCvlWadScale064[h] >= 0 && ghostSsCvlWadScale064[h] <= max_uint64;
}

persistent ghost mapping(address => mathint) ghostSsCvlWadScale164 {
    init_state axiom forall address h. ghostSsCvlWadScale164[h] == 0;
    // SAFE: the width of the uint64 scale
    axiom forall address h. ghostSsCvlWadScale164[h] >= 0 && ghostSsCvlWadScale164[h] <= max_uint64;
}

// The hook's commitmentLock, stored when the proxy is built, so it has no initial zero.
persistent ghost mapping(address => mathint) ghostSsCvlCommitmentLock256 {
    // SAFE: the width of the uint64 storage
    axiom forall address h. ghostSsCvlCommitmentLock256[h] >= 0 && ghostSsCvlCommitmentLock256[h] <= max_uint64;
}

// The hook's amplification, stored when the proxy is built, so it has no initial zero.
persistent ghost mapping(address => mathint) ghostSsCvlAmplification256 {
    // SAFE: the width of the uint64 storage
    axiom forall address h. ghostSsCvlAmplification256[h] >= 0 && ghostSsCvlAmplification256[h] <= max_uint64;
}

// ssAMMHook.invariantD on the model's book: each reserve times its frozen scale, then readD at the amplification.
function ssInvariantDCVL(address h) returns uint256 {
    return readDSsAMMMathCVL(require_uint256(ghostSsCvlReserve0128[h] * ghostSsCvlWadScale064[h]),
        require_uint256(ghostSsCvlReserve1128[h] * ghostSsCvlWadScale164[h]),
        require_uint256(ghostSsCvlAmplification256[h]));
}

// The rent the next settleRent pays a holder, USDC 6 dp. The core's rent index that feeds it is not visible here.
persistent ghost mapping(address => mapping(address => mathint)) ghostSsCvlRentOwed256 {
    init_state axiom forall address h. forall address o. ghostSsCvlRentOwed256[h][o] == 0;
    // SAFE: the width of the uint256 payout
    axiom forall address h. forall address o.
        ghostSsCvlRentOwed256[h][o] >= 0 && ghostSsCvlRentOwed256[h][o] <= max_uint256;
}

// Each owner's held legs: a leg of an exit the token refused stays in the hook's row, booked for the owner until
// claimEscrow pays it. A sweep leaves the totals in place.
persistent ghost mapping(address => mapping(address => mathint)) ghostSsCvlEscrow0256 {
    init_state axiom forall address h. forall address o. ghostSsCvlEscrow0256[h][o] == 0;
    // SAFE: the width of the uint256 escrow row
    axiom forall address h. forall address o.
        ghostSsCvlEscrow0256[h][o] >= 0 && ghostSsCvlEscrow0256[h][o] <= max_uint256;
}

persistent ghost mapping(address => mapping(address => mathint)) ghostSsCvlEscrow1256 {
    init_state axiom forall address h. forall address o. ghostSsCvlEscrow1256[h][o] == 0;
    // SAFE: the width of the uint256 escrow row
    axiom forall address h. forall address o.
        ghostSsCvlEscrow1256[h][o] >= 0 && ghostSsCvlEscrow1256[h][o] <= max_uint256;
}

persistent ghost mapping(address => mathint) ghostSsCvlEscrowTotal0128 {
    init_state axiom forall address h. ghostSsCvlEscrowTotal0128[h] == 0;
    // SAFE: the width of the uint128 escrow total
    axiom forall address h. ghostSsCvlEscrowTotal0128[h] >= 0 && ghostSsCvlEscrowTotal0128[h] <= max_uint128;
}

persistent ghost mapping(address => mathint) ghostSsCvlEscrowTotal1128 {
    init_state axiom forall address h. ghostSsCvlEscrowTotal1128[h] == 0;
    // SAFE: the width of the uint128 escrow total
    axiom forall address h. ghostSsCvlEscrowTotal1128[h] >= 0 && ghostSsCvlEscrowTotal1128[h] <= max_uint128;
}

// The keeper the bound core names, the only caller claimEscrow admits. No setup binds it to the core's keeper
// field, so here it is one fixed address per hook, any address.
persistent ghost mapping(address => address) ghostSsCvlKeeper;

// Call record: every call into a mutator of the hook (the five liquidity doors, settleRent and claimEscrow), and
// the owner or holder the last one named.
persistent ghost mapping(address => mathint) ghostSsCvlMutatorCalls {
    init_state axiom forall address h. ghostSsCvlMutatorCalls[h] == 0;
}

persistent ghost mapping(address => address) ghostSsCvlLastOwner {
    init_state axiom forall address h. ghostSsCvlLastOwner[h] == 0;
}

function ssPoolKeyCVL(address h) returns MetaVifiHarness.PoolKey {
    MetaVifiHarness.PoolKey key;
    require(key.currency0 == ghostSsCvlKeyCurrency0[h] && key.currency1 == ghostSsCvlKeyCurrency1[h]
        && to_mathint(key.fee) == ghostSsCvlKeyFee24[h] && to_mathint(key.tickSpacing) == ghostSsCvlKeyTickSpacing24[h]
        && key.hooks == ghostSsCvlKeyHooks[h],
        "SAFE: binds the key to the one the hook keeps");
    return key;
}

function ssReservesCVL(address h) returns (uint256, uint256) {
    return (require_uint256(ghostSsCvlReserve0128[h]), require_uint256(ghostSsCvlReserve1128[h]));
}

function ssWadScalesCVL(address h) returns (uint256, uint256) {
    return (require_uint256(ghostSsCvlWadScale064[h]), require_uint256(ghostSsCvlWadScale164[h]));
}

function ssRecordCVL(address h) {
    ghostSsCvlMutatorCalls[h] = ghostSsCvlMutatorCalls[h] + 1;
}

function ssRecordOwnerCVL(address h, address owner) {
    ssRecordCVL(h);
    ghostSsCvlLastOwner[h] = owner;
}

function ssOnlyCoreCVL(address h, address caller) {
    require(caller == ghostSsCvlCore[h], "ASSERT: NotCore, only the bound core calls");
}

// The owner the salt names; the core packs it into the low 160 bits.
function ssSaltOwnerCVL(bytes32 salt) returns address {
    address owner;
    require(owner != 0 && to_bytes32(owner) == salt, "ASSERT: ShareRecipientNotAnAddress on the salt");
    return owner;
}

// SCOPE: the legs land on the hook's own ledger row, which stands for its PoolManager claims and its held tokens
// TRUSTED: drops PoolNotInitialized; the factory initializes the pool before it registers the currency
function ssAddLiquidityCVL(address h,address caller, BaseCustomAccounting.AddLiquidityParams params) returns int256 {
    ssOnlyCoreCVL(h, caller);
    address owner = ssSaltOwnerCVL(params.userInputSalt);
    mathint amount0 = params.amount0Desired;
    mathint amount1 = params.amount1Desired;
    require(amount0 <= SS_CVL_MAX_INT128() && amount1 <= SS_CVL_MAX_INT128(),
        "ASSERT: SafeCastOverflowedUintToInt on a leg");
    require(ghostSsCvlReserve0128[h] + amount0 <= max_uint128 && ghostSsCvlReserve1128[h] + amount1 <= max_uint128,
        "ASSERT: SafeCastOverflowedUintDowncast on a reserve");
    uint256 minted;
    mathint locked = ghostSsCvlTotalShares256[h] == 0 ? SS_CVL_MINIMUM_LIQUIDITY() : 0;
    require(ghostSsCvlTotalShares256[h] + locked + minted <= max_uint256
        && ghostSsCvlShares256[h][owner] + minted <= max_uint256,
        "ASSERT: checked share addition overflows");

    ssRecordOwnerCVL(h, owner);
    ghostSsCvlReserve0128[h] = ghostSsCvlReserve0128[h] + amount0;
    ghostSsCvlReserve1128[h] = ghostSsCvlReserve1128[h] + amount1;
    if (locked != 0) {
        ghostSsCvlShares256[h][0] = SS_CVL_MINIMUM_LIQUIDITY();
    }
    ghostSsCvlTotalShares256[h] = ghostSsCvlTotalShares256[h] + locked + minted;
    ghostSsCvlShares256[h][owner] = ghostSsCvlShares256[h][owner] + minted;

    // The core approved the hook for exactly the two legs; the hook pulls both in full.
    if (amount0 > 0) {
        require(transferFromERC20CVL(ghostSsCvlKeyCurrency0[h], h, caller, h, require_uint256(amount0)),
            "ASSERT: the first leg's pull succeeds");
    }
    if (amount1 > 0) {
        require(transferFromERC20CVL(ghostSsCvlKeyCurrency1[h], h, caller, h, require_uint256(amount1)),
            "ASSERT: the second leg's pull succeeds");
    }
    return require_int256(DELTA_WORD_BITOPS(0 - amount0, 0 - amount1));
}

function ssRequestRemoveLiquidityCVL(address h, address caller, uint256 timestamp, address owner, uint256 sharesOut)
    returns uint256
{
    ssOnlyCoreCVL(h, caller);
    require(to_mathint(sharesOut) <= ghostSsCvlShares256[h][owner], "ASSERT: InsufficientShares above the row");
    require(to_mathint(sharesOut) <= ghostSsCvlTotalShares256[h], "ASSERT: checked share subtraction underflows");
    mathint unlocksAt = timestamp + ghostSsCvlCommitmentLock256[h];
    require(unlocksAt <= max_uint256, "ASSERT: checked unlock time addition overflows");
    require(ghostSsCvlPendingShares256[h][owner] + sharesOut <= max_uint256
        && ghostSsCvlTotalPending256[h] + sharesOut <= max_uint256,
        "ASSERT: checked pending addition overflows");

    ssRecordOwnerCVL(h, owner);
    ghostSsCvlShares256[h][owner] = ghostSsCvlShares256[h][owner] - sharesOut;
    ghostSsCvlTotalShares256[h] = ghostSsCvlTotalShares256[h] - sharesOut;
    ghostSsCvlPendingShares256[h][owner] = ghostSsCvlPendingShares256[h][owner] + sharesOut;
    ghostSsCvlTotalPending256[h] = ghostSsCvlTotalPending256[h] + sharesOut;
    return require_uint256(unlocksAt);
}

// One leg paid to `to` out of the hook's row, or kept there. Any token may refuse a leg here: the model does not
// know which tokens refuse, so whether a nonzero leg is paid is free. Returns what was paid.
function ssTryPayCVL(address token, address h, address to, mathint amount) returns mathint {
    bool taken;
    mathint paid = (amount != 0 && taken) ? amount : 0;
    if (paid > 0) {
        require(transferERC20CVL(token, h, to, require_uint256(paid)), "ASSERT: a taken leg is paid");
    }
    return paid;
}

// Takes `burnt` shares' pro rata slice of both reserves, floored; pays each leg to the owner or holds it in the
// owner's escrow, and returns the two legs paid.
function ssPayOutCVL(address h, address owner, mathint burnt, mathint supply) returns (mathint, mathint) {
    mathint amount0 = burnt == 0 ? 0 : ghostSsCvlReserve0128[h] * burnt / supply;
    mathint amount1 = burnt == 0 ? 0 : ghostSsCvlReserve1128[h] * burnt / supply;
    require(amount0 <= ghostSsCvlReserve0128[h] && amount1 <= ghostSsCvlReserve1128[h],
        "ASSERT: checked reserve subtraction underflows");
    require(amount0 <= SS_CVL_MAX_INT128() && amount1 <= SS_CVL_MAX_INT128(),
        "ASSERT: SafeCastOverflowedUintToInt on a leg");
    ghostSsCvlReserve0128[h] = ghostSsCvlReserve0128[h] - amount0;
    ghostSsCvlReserve1128[h] = ghostSsCvlReserve1128[h] - amount1;
    mathint paid0 = ssTryPayCVL(ghostSsCvlKeyCurrency0[h], h, owner, amount0);
    mathint paid1 = ssTryPayCVL(ghostSsCvlKeyCurrency1[h], h, owner, amount1);
    mathint held0 = amount0 - paid0;
    mathint held1 = amount1 - paid1;
    require(ghostSsCvlEscrow0256[h][owner] + held0 <= max_uint256
        && ghostSsCvlEscrow1256[h][owner] + held1 <= max_uint256,
        "ASSERT: checked escrow addition overflows");
    require(ghostSsCvlEscrowTotal0128[h] + held0 <= max_uint128 && ghostSsCvlEscrowTotal1128[h] + held1 <= max_uint128,
        "ASSERT: SafeCastOverflowedUintDowncast on an escrow total");
    ghostSsCvlEscrow0256[h][owner] = ghostSsCvlEscrow0256[h][owner] + held0;
    ghostSsCvlEscrow1256[h][owner] = ghostSsCvlEscrow1256[h][owner] + held1;
    ghostSsCvlEscrowTotal0128[h] = ghostSsCvlEscrowTotal0128[h] + held0;
    ghostSsCvlEscrowTotal1128[h] = ghostSsCvlEscrowTotal1128[h] + held1;
    return (paid0, paid1);
}

function ssRemoveLiquidityCVL(address h, address caller, BaseCustomAccounting.RemoveLiquidityParams params)
    returns int256
{
    ssOnlyCoreCVL(h, caller);
    address owner = ssSaltOwnerCVL(params.userInputSalt);
    mathint burnt = ghostSsCvlPendingShares256[h][owner];
    mathint supply = ghostSsCvlTotalShares256[h] + ghostSsCvlTotalPending256[h];
    require(burnt <= ghostSsCvlTotalPending256[h], "ASSERT: checked pending subtraction underflows");

    ssRecordOwnerCVL(h, owner);
    ghostSsCvlPendingShares256[h][owner] = 0;
    ghostSsCvlTotalPending256[h] = ghostSsCvlTotalPending256[h] - burnt;
    mathint amount0;
    mathint amount1;
    amount0, amount1 = ssPayOutCVL(h, owner, burnt, supply);
    return require_int256(DELTA_WORD_BITOPS(amount0, amount1));
}

function ssClaimBookCVL(address h, address caller, address owner) returns (uint256, uint256) {
    ssOnlyCoreCVL(h, caller);
    mathint active = ghostSsCvlShares256[h][owner];
    mathint pending = ghostSsCvlPendingShares256[h][owner];
    mathint supply = ghostSsCvlTotalShares256[h] + ghostSsCvlTotalPending256[h];
    require(active <= ghostSsCvlTotalShares256[h] && pending <= ghostSsCvlTotalPending256[h],
        "ASSERT: checked share subtraction underflows");

    ssRecordOwnerCVL(h, owner);
    ghostSsCvlShares256[h][owner] = 0;
    ghostSsCvlTotalShares256[h] = ghostSsCvlTotalShares256[h] - active;
    ghostSsCvlPendingShares256[h][owner] = 0;
    ghostSsCvlTotalPending256[h] = ghostSsCvlTotalPending256[h] - pending;
    mathint amount0;
    mathint amount1;
    amount0, amount1 = ssPayOutCVL(h, owner, active + pending, supply);
    return (require_uint256(amount0), require_uint256(amount1));
}

// Pays the owner's held legs, each on its own; a leg the token refuses again stays held. Returns the legs paid.
function ssClaimEscrowCVL(address h, address caller, address owner) returns (uint256, uint256) {
    require(caller == ghostSsCvlKeeper[h], "ASSERT: NotKeeper, only the core's keeper calls");
    mathint held0 = ghostSsCvlEscrow0256[h][owner];
    mathint held1 = ghostSsCvlEscrow1256[h][owner];
    require(held0 != 0 || held1 != 0, "ASSERT: NothingEscrowed on an owner holding nothing");
    require(held0 <= ghostSsCvlEscrowTotal0128[h] && held1 <= ghostSsCvlEscrowTotal1128[h],
        "ASSERT: checked escrow subtraction underflows");

    ssRecordOwnerCVL(h, owner);
    mathint paid0 = ssTryPayCVL(ghostSsCvlKeyCurrency0[h], h, owner, held0);
    mathint paid1 = ssTryPayCVL(ghostSsCvlKeyCurrency1[h], h, owner, held1);
    require(paid0 != 0 || paid1 != 0, "ASSERT: EscrowRefused when neither leg is paid");
    ghostSsCvlEscrow0256[h][owner] = held0 - paid0;
    ghostSsCvlEscrow1256[h][owner] = held1 - paid1;
    ghostSsCvlEscrowTotal0128[h] = ghostSsCvlEscrowTotal0128[h] - paid0;
    ghostSsCvlEscrowTotal1128[h] = ghostSsCvlEscrowTotal1128[h] - paid1;
    return (require_uint256(paid0), require_uint256(paid1));
}

// Pays what no share and no held leg owns: the hook's row above each reserve and escrow total, and, once the locked
// row is the only owner left, the reserves with it.
function ssSweepCVL(address h, address caller, address to0, address to1) returns (uint256, uint256) {
    ssOnlyCoreCVL(h, caller);
    ssRecordCVL(h);
    if (ghostSsCvlTotalPending256[h] == 0 && ghostSsCvlTotalShares256[h] == SS_CVL_MINIMUM_LIQUIDITY()) {
        ghostSsCvlReserve0128[h] = 0;
        ghostSsCvlReserve1128[h] = 0;
        ghostSsCvlShares256[h][0] = 0;
        ghostSsCvlTotalShares256[h] = 0;
    }
    address token0 = ghostSsCvlKeyCurrency0[h];
    address token1 = ghostSsCvlKeyCurrency1[h];
    mathint amount0 = ghostERC20Balances128[token0][h] - ghostSsCvlReserve0128[h] - ghostSsCvlEscrowTotal0128[h];
    mathint amount1 = ghostERC20Balances128[token1][h] - ghostSsCvlReserve1128[h] - ghostSsCvlEscrowTotal1128[h];
    require(amount0 >= 0 && amount1 >= 0, "UNSAFE: claims back reserves, unproven past ssAMMHook (S04)");
    if (amount0 > 0) {
        require(transferERC20CVL(token0, h, to0, require_uint256(amount0)), "ASSERT: the first leg's sweep succeeds");
    }
    if (amount1 > 0) {
        require(transferERC20CVL(token1, h, to1, require_uint256(amount1)), "ASSERT: the second leg's sweep succeeds");
    }
    return (require_uint256(amount0), require_uint256(amount1));
}

// Pays the holder's banked rent. What the holder is owed afterwards is free: the core's rent index may have moved
// since, and this model does not see it.
function ssSettleRentCVL(address h, address caller, address holder) returns uint256 {
    ssOnlyCoreCVL(h, caller);
    mathint owed = ghostSsCvlRentOwed256[h][holder];
    uint256 next;
    ssRecordOwnerCVL(h, holder);
    ghostSsCvlRentOwed256[h][holder] = next;
    return require_uint256(owed);
}

// Binds one hook a registered currency names: the core it reports to, the key it bound and the shape of its book.
function setupssAMMHookCVL(address h, address core, address currency0, address currency1, mathint fee,
    mathint tickSpacing)
{
    require(h != 0 && h != core && h != currency0 && h != currency1,
        "TRUSTED: the hook is apart from the core and its legs");
    require(ghostSsCvlCore[h] == core, "TRUSTED: the factory binds the hook to this core");
    require(ghostSsCvlKeyCurrency0[h] == currency0 && ghostSsCvlKeyCurrency1[h] == currency1
        && ghostSsCvlKeyFee24[h] == fee && ghostSsCvlKeyTickSpacing24[h] == tickSpacing && ghostSsCvlKeyHooks[h] == h,
        "TRUSTED: a genuine hook reports its key");
    require(ghostSsCvlCommitmentLock256[h] >= SS_CVL_MIN_COMMITMENT_LOCK(),
        "TRUSTED: the factory floors the lock at one day");
    require(SS_CVL_SCALE_OF(to_mathint(ghostERC20Decimals8[currency0]), ghostSsCvlWadScale064[h])
        && SS_CVL_SCALE_OF(to_mathint(ghostERC20Decimals8[currency1]), ghostSsCvlWadScale164[h]),
        "UNSAFE: scales fit decimals, unproven past ssAMMHook (S06)");
    require(ghostSsCvlTotalShares256[h] == 0
        ? (ghostSsCvlTotalPending256[h] == 0 && ghostSsCvlReserve0128[h] == 0 && ghostSsCvlReserve1128[h] == 0
            && ghostSsCvlShares256[h][0] == 0)
        : (ghostSsCvlShares256[h][0] == SS_CVL_MINIMUM_LIQUIDITY()
            && ghostSsCvlTotalShares256[h] >= SS_CVL_MINIMUM_LIQUIDITY()),
        "UNSAFE: empty pool shape, unproven past ssAMMHook (S03)");
    require(forall address o. o != 0
        => ghostSsCvlShares256[h][o] + ghostSsCvlShares256[h][0] <= ghostSsCvlTotalShares256[h],
        "UNSAFE: rows fit the total, unproven past ssAMMHook (S01)");
    require(forall address o. ghostSsCvlPendingShares256[h][o] <= ghostSsCvlTotalPending256[h],
        "UNSAFE: pending rows fit, unproven past ssAMMHook (S02)");
    require(ghostERC20Balances128[currency0][h] >= ghostSsCvlReserve0128[h] + ghostSsCvlEscrowTotal0128[h]
        && ghostERC20Balances128[currency1][h] >= ghostSsCvlReserve1128[h] + ghostSsCvlEscrowTotal1128[h],
        "UNSAFE: claims back reserves, unproven past ssAMMHook (S04)");
}

// The book of a hook a registration opens, on top of setupssAMMHookCVL for that hook: the factory binds it just
// before it registers the currency, and an unbound hook refuses every deposit.
function setupssAMMHookCVLFresh(address h) {
    require(ghostSsCvlTotalShares256[h] == 0 && ghostSsCvlTotalPending256[h] == 0
        && ghostSsCvlReserve0128[h] == 0 && ghostSsCvlReserve1128[h] == 0
        && ghostSsCvlEscrowTotal0128[h] == 0 && ghostSsCvlEscrowTotal1128[h] == 0
        && (forall address o. ghostSsCvlShares256[h][o] == 0 && ghostSsCvlPendingShares256[h][o] == 0
            && ghostSsCvlRentOwed256[h][o] == 0 && ghostSsCvlEscrow0256[h][o] == 0 && ghostSsCvlEscrow1256[h][o] == 0),
        "TRUSTED: an unbound hook takes no deposit");
}
