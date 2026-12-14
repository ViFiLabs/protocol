// No scene compiles the v4 PoolManager: its callers meet it through these answers, keyed by the PoolManager address.

import "../tokens/erc20.spec";
import "../tokens/erc6909.spec";
import "../delta_word.spec";
import "setup/PoolManager_lock_slot.spec";

methods {
    // UNSAFE: drops ManagerLocked, so a sync outside an open lock is answered as inside one
    function _.sync(CurrencyLibrary.Currency currency) external
        => syncPoolManagerCVL(calledContract, currency) expect void UNRESOLVED;

    // UNSAFE: drops ManagerLocked and NonzeroNativeValue
    function _.settle() external with (env e)
        => settlePoolManagerCVL(calledContract, e.msg.sender, e.msg.value) expect uint256 UNRESOLVED;

    // UNSAFE: drops ManagerLocked
    function _.take(CurrencyLibrary.Currency currency, address to, uint256 amount) external with (env e)
        => takePoolManagerCVL(calledContract, e.msg.sender, currency, to, amount) expect void UNRESOLVED;

    // UNSAFE: drops ManagerLocked
    function _.mint(address to, uint256 id, uint256 amount) external with (env e)
        => mintPoolManagerCVL(calledContract, e.msg.sender, to, id, amount) expect void UNRESOLVED;

    // UNSAFE: drops ManagerLocked
    function _.burn(address from, uint256 id, uint256 amount) external with (env e)
        => burnPoolManagerCVL(calledContract, e.msg.sender, from, id, amount) expect void UNRESOLVED;

    function _.balanceOf(address owner, uint256 id) external
        => balanceOfERC6909CVL(calledContract, owner, id) expect uint256 UNRESOLVED;

    // UNSAFE: drops ManagerLocked, SwapAmountCannotBeZero, PoolNotInitialized, delta pools' limits, hook callbacks
    function _.swap(PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData) external with (env e)
        => swapPoolManagerCVL(calledContract, e.msg.sender, key, params)
        expect BalanceDeltaLibrary.BalanceDelta UNRESOLVED;

    // UNSAFE: drops ManagerLocked, PoolNotInitialized, the tick checks, the liquidity cap; hook callbacks never run
    function _.modifyLiquidity(PoolIdLibrary.PoolKey key, Hooks.ModifyLiquidityParams params, bytes hookData)
        external with (env e)
        => modifyLiquidityPoolManagerCVL(calledContract, e.msg.sender, key, params)
        expect (BalanceDeltaLibrary.BalanceDelta, BalanceDeltaLibrary.BalanceDelta) UNRESOLVED;

    function _.exttload(bytes32 slot) external
        => exttloadPoolManagerCVL(calledContract, slot) expect bytes32 UNRESOLVED;

    // Reached only by a StateLibrary read the summaries below do not replace; the counter shows it
    function _.extsload(bytes32 slot) external
        => extsloadPoolManagerCVL() expect bytes32 UNRESOLVED;

    // TRUSTED: Uniswap governance leaves the protocol fee at zero, so slot0 reads a zero protocol fee
    function StateLibrary.getSlot0(address manager, StateLibrary.PoolId poolId) internal
        returns (uint160, int24, uint24, uint24)
        => getSlot0PoolManagerCVL(manager, poolId);

    function StateLibrary.getLiquidity(address manager, StateLibrary.PoolId poolId) internal returns (uint128)
        => getLiquidityPoolManagerCVL(manager, poolId);

    function StateLibrary.getPositionLiquidity(address manager, StateLibrary.PoolId poolId, bytes32 positionId)
        internal returns (uint128)
        => getPositionLiquidityPoolManagerCVL(manager, poolId, positionId);

    // The pool id as the image the swap and liquidity answers key by
    function PoolIdLibrary.toId(PoolIdLibrary.PoolKey memory poolKey) internal returns (PoolIdLibrary.PoolId)
        => poolIdPoolManagerCVL(poolKey);

    // The position key as the image the liquidity answer keys by
    function Position.calculatePositionKey(address owner, int24 tickLower, int24 tickUpper, bytes32 salt)
        internal returns (bytes32)
        => positionKeyPoolManagerCVL(owner, tickLower, tickUpper, salt);
}

// TickMath's band of an initialized pool's price and tick
definition PM_MIN_SQRT_PRICE() returns mathint = 4295128739;
definition PM_MAX_SQRT_PRICE() returns mathint = 1461446703485210103287273052203988822378723970342;
definition PM_MIN_TICK() returns mathint = -887272;
definition PM_MAX_TICK() returns mathint = 887272;
// no built in signed width constants
definition PM_MIN_INT128() returns mathint = -170141183460469231731687303715884105728;
definition PM_MAX_INT128() returns mathint = 170141183460469231731687303715884105727;
definition PM_MIN_INT256() returns mathint =
    -57896044618658097711785492504343953926634992332820282019728792003956564819968;
definition PM_MAX_INT256() returns mathint =
    57896044618658097711785492504343953926634992332820282019728792003956564819967;

// A hook address flags the delta returning swap callbacks in bits 3 and 2, the liquidity ones in bits 1 and 0
definition PM_HOOK_RETURNS_SWAP_DELTA(address hooks) returns bool = to_mathint(hooks) % 16 >= 4;
definition PM_HOOK_RETURNS_LIQUIDITY_DELTA(address hooks) returns bool = to_mathint(hooks) % 4 != 0;

// The PoolManager's unlock flag
persistent ghost mapping(address => bool) ghostPoolManagerUnlocked;

// The open flash accounting delta of each (PoolManager, account, currency)
persistent ghost mapping(address => mapping(address => mapping(address => mathint))) ghostPoolManagerCurrencyDelta {
    // SAFE: restates the int256 width the PoolManager's checked addition keeps
    axiom forall address pm. forall address account. forall address currency.
        ghostPoolManagerCurrencyDelta[pm][account][currency] >= PM_MIN_INT256()
        && ghostPoolManagerCurrencyDelta[pm][account][currency] <= PM_MAX_INT256();
}

// The currency sync last recorded, zero when none is pending
persistent ghost mapping(address => address) ghostPoolManagerSyncedCurrency;

// The PoolManager's balance of the synced currency when sync ran
persistent ghost mapping(address => mathint) ghostPoolManagerSyncedReserves256 {
    // SAFE: restates the uint256 width of the transient reserve slot
    axiom forall address pm.
        ghostPoolManagerSyncedReserves256[pm] >= 0 && ghostPoolManagerSyncedReserves256[pm] <= max_uint256;
}

// slot0 price of each pool, zero until the pool is initialized
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostPoolManagerSqrtPriceX96 {
    // TRUSTED: the canonical PoolManager keeps an initialized price inside TickMath's band
    axiom forall address pm. forall bytes32 pid.
        ghostPoolManagerSqrtPriceX96[pm][pid] == 0
        || (ghostPoolManagerSqrtPriceX96[pm][pid] >= PM_MIN_SQRT_PRICE()
            && ghostPoolManagerSqrtPriceX96[pm][pid] < PM_MAX_SQRT_PRICE());
}

// slot0 tick of each pool
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostPoolManagerTick {
    // TRUSTED: the canonical PoolManager keeps the tick inside TickMath's band
    axiom forall address pm. forall bytes32 pid.
        ghostPoolManagerTick[pm][pid] >= PM_MIN_TICK() && ghostPoolManagerTick[pm][pid] <= PM_MAX_TICK();
}

// slot0 LP fee of each pool
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostPoolManagerLpFee24 {
    // SAFE: restates the uint24 width of the fee field
    axiom forall address pm. forall bytes32 pid.
        ghostPoolManagerLpFee24[pm][pid] >= 0 && ghostPoolManagerLpFee24[pm][pid] <= max_uint24;
}

// True for a pool whose hook refuses every donation
persistent ghost mapping(address => mapping(bytes32 => bool)) ghostPoolManagerDonationFree;

// In range liquidity of each pool
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostPoolManagerLiquidity128 {
    // SAFE: restates the uint128 width of the liquidity field
    axiom forall address pm. forall bytes32 pid.
        ghostPoolManagerLiquidity128[pm][pid] >= 0 && ghostPoolManagerLiquidity128[pm][pid] <= max_uint128;
}

// Liquidity of each position of each pool
persistent ghost mapping(address => mapping(bytes32 => mapping(bytes32 => mathint)))
    ghostPoolManagerPositionLiquidity128 {
    // SAFE: restates the uint128 width of a position's liquidity
    axiom forall address pm. forall bytes32 pid. forall bytes32 positionId.
        ghostPoolManagerPositionLiquidity128[pm][pid][positionId] >= 0
        && ghostPoolManagerPositionLiquidity128[pm][pid][positionId] <= max_uint128;
}

// The pool id keccak takes over a pool key
persistent ghost ghostPoolManagerPoolId(address, address, uint24, int24, address) returns bytes32 {
    // SAFE: the image is injective, as the prover's keccak axioms are, so two keys never share a pool
    axiom forall address c0. forall address c1. forall uint24 fee. forall int24 spacing. forall address hooks.
        ghostPoolManagerPoolIdCurrency0(ghostPoolManagerPoolId(c0, c1, fee, spacing, hooks)) == c0
        && ghostPoolManagerPoolIdCurrency1(ghostPoolManagerPoolId(c0, c1, fee, spacing, hooks)) == c1
        && ghostPoolManagerPoolIdFee(ghostPoolManagerPoolId(c0, c1, fee, spacing, hooks)) == fee
        && ghostPoolManagerPoolIdSpacing(ghostPoolManagerPoolId(c0, c1, fee, spacing, hooks)) == spacing
        && ghostPoolManagerPoolIdHooks(ghostPoolManagerPoolId(c0, c1, fee, spacing, hooks)) == hooks;
}

persistent ghost ghostPoolManagerPoolIdCurrency0(bytes32) returns address;
persistent ghost ghostPoolManagerPoolIdCurrency1(bytes32) returns address;
persistent ghost ghostPoolManagerPoolIdFee(bytes32) returns uint24;
persistent ghost ghostPoolManagerPoolIdSpacing(bytes32) returns int24;
persistent ghost ghostPoolManagerPoolIdHooks(bytes32) returns address;

// The position key keccak takes over (owner, tickLower, tickUpper, salt)
persistent ghost ghostPoolManagerPositionKey(address, int24, int24, bytes32) returns bytes32 {
    // SAFE: the image is injective, as the prover's keccak axioms are, so two positions never share a key
    axiom forall address owner. forall int24 lower. forall int24 upper. forall bytes32 salt.
        ghostPoolManagerPositionKeyOwner(ghostPoolManagerPositionKey(owner, lower, upper, salt)) == owner
        && ghostPoolManagerPositionKeyLower(ghostPoolManagerPositionKey(owner, lower, upper, salt)) == lower
        && ghostPoolManagerPositionKeyUpper(ghostPoolManagerPositionKey(owner, lower, upper, salt)) == upper
        && ghostPoolManagerPositionKeySalt(ghostPoolManagerPositionKey(owner, lower, upper, salt)) == salt;
}

persistent ghost ghostPoolManagerPositionKeyOwner(bytes32) returns address;
persistent ghost ghostPoolManagerPositionKeyLower(bytes32) returns int24;
persistent ghost ghostPoolManagerPositionKeyUpper(bytes32) returns int24;
persistent ghost ghostPoolManagerPositionKeySalt(bytes32) returns bytes32;

// Calls the summaries answered, so a sanity rule can show each one reached the bytecode
persistent ghost mathint ghostPoolManagerPoolIdHits;
persistent ghost mathint ghostPoolManagerPositionKeyHits;
persistent ghost mathint ghostPoolManagerPoolReadHits;
persistent ghost mathint ghostPoolManagerPositionReadHits;
persistent ghost mathint ghostPoolManagerExtsloadHits;

function poolIdPoolManagerCVL(PoolIdLibrary.PoolKey poolKey) returns PoolIdLibrary.PoolId {
    ghostPoolManagerPoolIdHits = ghostPoolManagerPoolIdHits + 1;
    PoolIdLibrary.PoolId poolId;
    require(poolId == ghostPoolManagerPoolId(poolKey.currency0, poolKey.currency1, poolKey.fee,
        poolKey.tickSpacing, poolKey.hooks), "SAFE: binds the pool id to the image of its key");
    return poolId;
}

function positionKeyPoolManagerCVL(address owner, int24 tickLower, int24 tickUpper, bytes32 salt) returns bytes32 {
    ghostPoolManagerPositionKeyHits = ghostPoolManagerPositionKeyHits + 1;
    return ghostPoolManagerPositionKey(owner, tickLower, tickUpper, salt);
}

// The currency a claim id names: its low 160 bits, as CurrencyLibrary.fromId reads them
function currencyOfIdPoolManagerCVL(uint256 id) returns address {
    address currency;
    require(to_mathint(currency) == id % 2^160, "SAFE: binds the currency to the claim id's low 160 bits");
    return currency;
}

// Applies one signed amount to an account's open delta, as the PoolManager's _accountDelta does
function accountDeltaPoolManagerCVL(address pm, address account, address currency, mathint amount) {
    ghostPoolManagerCurrencyDelta[pm][account][currency] = ghostPoolManagerCurrencyDelta[pm][account][currency]
        + amount;
}

function syncPoolManagerCVL(address pm, address currency) {
    ghostPoolManagerSyncedCurrency[pm] = currency;
    if (currency != 0) {
        ghostPoolManagerSyncedReserves256[pm] = balanceOfERC20CVL(currency, pm);
    }
}

function settlePoolManagerCVL(address pm, address caller, uint256 value) returns uint256 {
    address currency = ghostPoolManagerSyncedCurrency[pm];
    mathint paid;
    if (currency == 0) {
        paid = value;
    } else {
        mathint reservesNow = balanceOfERC20CVL(currency, pm);
        require(reservesNow >= ghostPoolManagerSyncedReserves256[pm],
            "ASSERT: the PoolManager's checked subtraction refuses a balance that fell since sync");
        paid = reservesNow - ghostPoolManagerSyncedReserves256[pm];
        ghostPoolManagerSyncedCurrency[pm] = 0;
    }
    require(paid <= PM_MAX_INT128(), "ASSERT: SafeCastOverflow, the paid amount fits int128");
    accountDeltaPoolManagerCVL(pm, caller, currency, paid);
    return require_uint256(paid);
}

function takePoolManagerCVL(address pm, address caller, address currency, address to, uint256 amount) {
    require(to_mathint(amount) <= PM_MAX_INT128(), "ASSERT: SafeCastOverflow, the amount fits int128");
    require(currency != 0, "TRUSTED: every pool the protocol trades has two ERC20 legs, so no take pays native value");
    accountDeltaPoolManagerCVL(pm, caller, currency, 0 - amount);
    require(transferERC20CVL(currency, pm, to, amount), "ASSERT: the PoolManager pays a take from its own balance");
}

function mintPoolManagerCVL(address pm, address caller, address to, uint256 id, uint256 amount) {
    require(to_mathint(amount) <= PM_MAX_INT128(), "ASSERT: SafeCastOverflow, the amount fits int128");
    address currency = currencyOfIdPoolManagerCVL(id);
    accountDeltaPoolManagerCVL(pm, caller, currency, 0 - amount);
    require(mintERC6909CVL(pm, to, require_uint256(id % 2^160), amount), "ASSERT: the claim mint lands");
}

function burnPoolManagerCVL(address pm, address caller, address from, uint256 id, uint256 amount) {
    require(to_mathint(amount) <= PM_MAX_INT128(), "ASSERT: SafeCastOverflow, the amount fits int128");
    address currency = currencyOfIdPoolManagerCVL(id);
    uint256 claimId = require_uint256(id % 2^160);
    if (caller != from && !ghostERC6909Operators[pm][from][caller]) {
        require(ghostERC6909Allowances256[pm][from][caller][claimId] >= amount,
            "ASSERT: the caller's claim allowance covers the burn");
        if (ghostERC6909Allowances256[pm][from][caller][claimId] != max_uint256) {
            ghostERC6909Allowances256[pm][from][caller][claimId] =
                ghostERC6909Allowances256[pm][from][caller][claimId] - amount;
        }
    }
    accountDeltaPoolManagerCVL(pm, caller, currency, amount);
    require(burnERC6909CVL(pm, from, claimId, amount), "ASSERT: the claim burn lands");
}

function exttloadPoolManagerCVL(address pm, bytes32 slot) returns bytes32 {
    if (slot == PM_IS_UNLOCKED_SLOT()) {
        return ghostPoolManagerUnlocked[pm] ? to_bytes32(1) : to_bytes32(0);
    }
    bytes32 word;
    return word;
}

function extsloadPoolManagerCVL() returns bytes32 {
    ghostPoolManagerExtsloadHits = ghostPoolManagerExtsloadHits + 1;
    bytes32 word;
    return word;
}

function getSlot0PoolManagerCVL(address manager, StateLibrary.PoolId poolId) returns (uint160, int24, uint24, uint24) {
    ghostPoolManagerPoolReadHits = ghostPoolManagerPoolReadHits + 1;
    return (
        require_uint160(ghostPoolManagerSqrtPriceX96[manager][poolId]),
        require_int24(ghostPoolManagerTick[manager][poolId]),
        0,
        require_uint24(ghostPoolManagerLpFee24[manager][poolId])
    );
}

function getLiquidityPoolManagerCVL(address manager, StateLibrary.PoolId poolId) returns uint128 {
    ghostPoolManagerPoolReadHits = ghostPoolManagerPoolReadHits + 1;
    return require_uint128(ghostPoolManagerLiquidity128[manager][poolId]);
}

function getPositionLiquidityPoolManagerCVL(address manager, StateLibrary.PoolId poolId, bytes32 positionId)
    returns uint128 {
    ghostPoolManagerPositionReadHits = ghostPoolManagerPositionReadHits + 1;
    return require_uint128(ghostPoolManagerPositionLiquidity128[manager][poolId][positionId]);
}

// The caller's swap legs: the specified leg at most amountSpecified and the other of the opposite sign on a pool
// whose hook returns no swap delta, else free in int128. Price in its band, liquidity redrawn, no position moves.
function swapPoolManagerCVL(address pm, address caller, PoolIdLibrary.PoolKey key, Hooks.SwapParams params)
    returns BalanceDeltaLibrary.BalanceDelta {
    bytes32 pid = ghostPoolManagerPoolId(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    bool exactIn = params.amountSpecified < 0;
    mathint specified;
    mathint unspecified;
    require(specified >= PM_MIN_INT128() && specified <= PM_MAX_INT128()
        && unspecified >= PM_MIN_INT128() && unspecified <= PM_MAX_INT128(),
        "ASSERT: SafeCastOverflow, both swap legs fit int128");
    if (!PM_HOOK_RETURNS_SWAP_DELTA(key.hooks)) {
        if (exactIn) {
            require(specified >= params.amountSpecified && specified <= 0 && unspecified >= 0,
                "TRUSTED: an exact input swap charges at most the input and pays a non negative output");
        } else {
            require(specified <= params.amountSpecified && specified >= 0 && unspecified <= 0,
                "TRUSTED: an exact output swap pays at most the output and charges a non positive input");
        }
    }
    mathint amount0 = params.zeroForOne == exactIn ? specified : unspecified;
    mathint amount1 = params.zeroForOne == exactIn ? unspecified : specified;
    mathint price;
    mathint tick;
    mathint liquidity;
    require(price >= PM_MIN_SQRT_PRICE() && price < PM_MAX_SQRT_PRICE()
        && tick >= PM_MIN_TICK() && tick <= PM_MAX_TICK(),
        "TRUSTED: the canonical PoolManager leaves the price and tick inside TickMath's band");
    if (!PM_HOOK_RETURNS_SWAP_DELTA(key.hooks)) {
        require(params.zeroForOne
            ? to_mathint(params.sqrtPriceLimitX96) < ghostPoolManagerSqrtPriceX96[pm][pid]
                && to_mathint(params.sqrtPriceLimitX96) > PM_MIN_SQRT_PRICE()
            : to_mathint(params.sqrtPriceLimitX96) > ghostPoolManagerSqrtPriceX96[pm][pid]
                && to_mathint(params.sqrtPriceLimitX96) < PM_MAX_SQRT_PRICE(),
            "ASSERT: PriceLimitAlreadyExceeded and PriceLimitOutOfBounds");
        require(params.zeroForOne
            ? price <= ghostPoolManagerSqrtPriceX96[pm][pid] && tick <= ghostPoolManagerTick[pm][pid]
                && price >= to_mathint(params.sqrtPriceLimitX96)
            : price >= ghostPoolManagerSqrtPriceX96[pm][pid] && tick >= ghostPoolManagerTick[pm][pid]
                && price <= to_mathint(params.sqrtPriceLimitX96),
            "TRUSTED: the price moves the swap's way, up to its limit");
    }
    ghostPoolManagerSqrtPriceX96[pm][pid] = price;
    ghostPoolManagerTick[pm][pid] = tick;
    ghostPoolManagerLiquidity128[pm][pid] = liquidity;
    accountDeltaPoolManagerCVL(pm, caller, key.currency0, amount0);
    accountDeltaPoolManagerCVL(pm, caller, key.currency1, amount1);
    BalanceDeltaLibrary.BalanceDelta delta;
    require(to_mathint(delta) == DELTA_WORD_BITOPS(amount0, amount1), "SAFE: binds the v4 packing of the legs");
    return delta;
}

// The position and, in range, the pool move by exactly the liquidity change; principal legs carry its sign, fees are
// non negative, zero if fee free and refusing donations; legs free in int128 if the hook returns a delta. Price fixed.
function modifyLiquidityPoolManagerCVL(address pm, address caller, PoolIdLibrary.PoolKey key,
    Hooks.ModifyLiquidityParams params) returns (BalanceDeltaLibrary.BalanceDelta, BalanceDeltaLibrary.BalanceDelta) {
    bytes32 pid = ghostPoolManagerPoolId(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    bytes32 positionId = ghostPoolManagerPositionKey(caller, params.tickLower, params.tickUpper, params.salt);
    mathint change = params.liquidityDelta;
    mathint before = ghostPoolManagerPositionLiquidity128[pm][pid][positionId];
    require(change >= PM_MIN_INT128() && change <= PM_MAX_INT128(),
        "ASSERT: SafeCastOverflow, the liquidity change fits int128");
    require(change != 0 || before != 0, "ASSERT: CannotUpdateEmptyPosition");
    require(before + change >= 0 && before + change <= max_uint128,
        "ASSERT: SafeCastOverflow, the position's liquidity stays inside uint128");
    // The scene's removal tie reads the core's position here, before the write; a scene without the core reads none.
    bool coreRemoval = pmCoreRemovalBeforeCVL(caller, key.currency0, key.currency1, change);
    ghostPoolManagerPositionLiquidity128[pm][pid][positionId] = before + change;
    mathint tick = ghostPoolManagerTick[pm][pid];
    if (params.tickLower <= tick && tick < params.tickUpper) {
        mathint active = ghostPoolManagerLiquidity128[pm][pid] + change;
        require(active >= 0 && active <= max_uint128,
            "ASSERT: SafeCastOverflow, the pool's in range liquidity stays inside uint128");
        ghostPoolManagerLiquidity128[pm][pid] = active;
    }
    mathint principal0;
    mathint principal1;
    mathint fees0;
    mathint fees1;
    if (change > 0) {
        require(principal0 <= 0 && principal1 <= 0, "TRUSTED: adding liquidity charges both legs");
    } else if (change < 0) {
        require(principal0 >= 0 && principal1 >= 0, "TRUSTED: removing liquidity pays both legs");
    } else {
        require(principal0 == 0 && principal1 == 0, "TRUSTED: a zero change moves no principal");
    }
    if (coreRemoval) {
        bool paysItsLegs = pmCoreRemovalPaysItsLegsCVL(key.currency0, principal0, principal1);
        require(paysItsLegs, "TRUSTED: v4 pays a removal the floored legs of its liquidity");
    }
    require(fees0 >= 0 && fees1 >= 0, "TRUSTED: fees accrue to a position, never from it");
    if (ghostPoolManagerLpFee24[pm][pid] == 0 && ghostPoolManagerDonationFree[pm][pid]) {
        require(fees0 == 0 && fees1 == 0, "TRUSTED: a fee free pool without donations accrues no fee");
    }
    mathint amount0 = principal0 + fees0;
    mathint amount1 = principal1 + fees1;
    if (PM_HOOK_RETURNS_LIQUIDITY_DELTA(key.hooks)) {
        mathint free0;
        mathint free1;
        amount0 = free0;
        amount1 = free1;
    }
    require(amount0 >= PM_MIN_INT128() && amount0 <= PM_MAX_INT128()
        && amount1 >= PM_MIN_INT128() && amount1 <= PM_MAX_INT128()
        && fees0 <= PM_MAX_INT128() && fees1 <= PM_MAX_INT128(),
        "ASSERT: SafeCastOverflow, every leg fits int128");
    accountDeltaPoolManagerCVL(pm, caller, key.currency0, amount0);
    accountDeltaPoolManagerCVL(pm, caller, key.currency1, amount1);
    BalanceDeltaLibrary.BalanceDelta callerDelta;
    BalanceDeltaLibrary.BalanceDelta feesAccrued;
    require(to_mathint(callerDelta) == DELTA_WORD_BITOPS(amount0, amount1), "SAFE: binds the v4 packing of the legs");
    require(to_mathint(feesAccrued) == DELTA_WORD_BITOPS(fees0, fees1), "SAFE: binds the v4 packing of the fees");
    return (callerDelta, feesAccrued);
}

// Binds the PoolManager a scene's contracts call.
function setupPoolManager(address pm) {
    require(pm != 0, "TRUSTED: the deployment wires a nonzero PoolManager into every immutable");
}

// A hook callback entered as the PoolManager runs inside a swap, which only an open lock admits.
function setupPoolManagerUnlocked(address pm) {
    require(ghostPoolManagerUnlocked[pm],
        "SCOPE: the PoolManager runs a swap and its hook callbacks only inside an open lock");
}

// A pool the factory opened: initialized when its currency was created.
function setupPoolManagerPoolInitialized(address pm, address currency0, address currency1, uint24 fee,
    int24 tickSpacing, address hooks) {
    require(ghostPoolManagerSqrtPriceX96[pm][ghostPoolManagerPoolId(currency0, currency1, fee, tickSpacing, hooks)]
        != 0,
        "TRUSTED: the factory initializes every pool when it opens the currency");
}

// The core's vpAMM pool: fee free, its hook refusing every donation. Stale: the hook now returns a delta that consumes
// the whole specified amount, and the pool's reserves are the hook's ledger, so this model no longer matches it.
function setupPoolManagerVpammPool(address pm, address currency0, address currency1, uint24 fee,
    int24 tickSpacing, address hooks) {
    bytes32 pid = ghostPoolManagerPoolId(currency0, currency1, fee, tickSpacing, hooks);
    require(ghostPoolManagerLpFee24[pm][pid] == 0, "TRUSTED: the factory opens the vpAMM pool with a zero fee");
    require(to_mathint(hooks) % 16 == 0,
        "TRUSTED: BaseHook validates the vpAMM hook's address against permissions that return no delta");
    require(ghostPoolManagerDonationFree[pm][pid],
        "UNSAFE: the vpAMM hook's beforeDonate refuses every donation, owed to the vpAMMHook scene");
}
