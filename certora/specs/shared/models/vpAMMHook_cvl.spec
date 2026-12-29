// The vpAMM hook as the core and the PoolManager meet it: its two ledger slots per pool, keyed by the hook address and
// the pool id, with deposit, withdraw and the swap pricing restated from src/hooks/vpAMMHook.sol and
// src/math/vpAMMMath.sol. No scene that imports this compiles the hook; the hooks/vpAMMHook scene runs the real one.
// PoolManager_cvl.spec imports it and supplies the delta booking and the take it calls.
// UNSAFE: the hook's claim balance is never read or moved, so ClaimsShort never fires

import "../math.spec";

methods {
    function _.reserves(PoolIdLibrary.PoolId id) external
        => vpammReservesCVL(calledContract, id) expect (uint256, uint256) UNRESOLVED;

    function _.priceReserves(PoolIdLibrary.PoolId id) external
        => vpammPriceReservesCVL(calledContract, id) expect (uint256, uint256) UNRESOLVED;

    // UNSAFE: drops UnauthorizedvpAMMLiquidity and KeyNotThisHook; only the core's library calls it
    function _.deposit(PoolIdLibrary.PoolKey key, uint256 amount0, uint256 amount1) external
        => vpammDepositCVL(calledContract, key, amount0, amount1) expect void UNRESOLVED;

    // UNSAFE: drops UnauthorizedvpAMMLiquidity and KeyNotThisHook; only the core's library calls it
    function _.withdraw(PoolIdLibrary.PoolKey key, uint256 amount0, uint256 amount1) external with (env e)
        => vpammWithdrawCVL(calledContract, e.msg.sender, key, amount0, amount1) expect void UNRESOLVED;
}

// SAFE: retyped file level VPAMM_DUST of vpAMMHook.sol, with no getter in these scenes
definition VPAMM_DUST_CVL() returns mathint = 1000000000000;

definition VPAMM_MAX_INT128() returns mathint = 170141183460469231731687303715884105727;

// The hook's PoolManager, which pays a withdrawal's two takes. A scene's setup binds it; unbound it is any address.
persistent ghost address ghostVpammPoolManager;

// reservesOf of the hook, in the key's currency order
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostVpammReserve0128 {
    // SAFE: restates the uint128 width of the reserve field
    axiom forall address hookAt. forall bytes32 pid.
        ghostVpammReserve0128[hookAt][pid] >= 0 && ghostVpammReserve0128[hookAt][pid] <= max_uint128;
}

persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostVpammReserve1128 {
    // SAFE: restates the uint128 width of the reserve field
    axiom forall address hookAt. forall bytes32 pid.
        ghostVpammReserve1128[hookAt][pid] >= 0 && ghostVpammReserve1128[hookAt][pid] <= max_uint128;
}

// lastPriceOf of the hook: unset when its currency0 half is zero
persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostVpammLastPrice0128 {
    // SAFE: restates the uint128 width of the reserve field
    axiom forall address hookAt. forall bytes32 pid.
        ghostVpammLastPrice0128[hookAt][pid] >= 0 && ghostVpammLastPrice0128[hookAt][pid] <= max_uint128;
}

persistent ghost mapping(address => mapping(bytes32 => mathint)) ghostVpammLastPrice1128 {
    // SAFE: restates the uint128 width of the reserve field
    axiom forall address hookAt. forall bytes32 pid.
        ghostVpammLastPrice1128[hookAt][pid] >= 0 && ghostVpammLastPrice1128[hookAt][pid] <= max_uint128;
}

// What every write of the hook leaves: a ledger and a stored price are each empty or hold both legs. Required
// where the pool is read, so no scene starts from a pool the hook cannot hold.
function vpammRequireLedgerCVL(address hookAt, bytes32 pid) {
    require((ghostVpammReserve0128[hookAt][pid] == 0) == (ghostVpammReserve1128[hookAt][pid] == 0),
        "SAFE: deposit and withdraw refuse a one legged ledger, and a swap leaves both legs positive");
    require((ghostVpammLastPrice0128[hookAt][pid] == 0) == (ghostVpammLastPrice1128[hookAt][pid] == 0),
        "SAFE: the stored price is a copy of a two legged ledger or unset");
}

// The ledger a scene starts from: these two legs and no stored price.
function vpammPinLedgerCVL(address hookAt, bytes32 pid, mathint reserve0, mathint reserve1) {
    require(ghostVpammReserve0128[hookAt][pid] == reserve0 && ghostVpammReserve1128[hookAt][pid] == reserve1
        && ghostVpammLastPrice0128[hookAt][pid] == 0 && ghostVpammLastPrice1128[hookAt][pid] == 0,
        "SCOPE: the vpAMM ledger at these two legs, no stored price");
}

// The ledger drained to a few units. Both legs are under VPAMM_DUST, so the hook still prices the pool from the pair
// it stored before the drain.
function vpammPinDrainedLedgerCVL(
    address hookAt, bytes32 pid, mathint reserve0, mathint reserve1, mathint price0, mathint price1
) {
    require(ghostVpammReserve0128[hookAt][pid] == reserve0 && ghostVpammReserve1128[hookAt][pid] == reserve1
        && ghostVpammLastPrice0128[hookAt][pid] == price0 && ghostVpammLastPrice1128[hookAt][pid] == price1,
        "SCOPE: the vpAMM ledger drained to a few units, the pair from before the drain stored as its price");
}

function vpammReservesCVL(address hookAt, bytes32 pid) returns (uint256, uint256) {
    vpammRequireLedgerCVL(hookAt, pid);
    return (
        require_uint256(ghostVpammReserve0128[hookAt][pid]),
        require_uint256(ghostVpammReserve1128[hookAt][pid])
    );
}

// The stored price while one is set, else the live ledger
function vpammPriceReservesCVL(address hookAt, bytes32 pid) returns (uint256, uint256) {
    vpammRequireLedgerCVL(hookAt, pid);
    bool stored = ghostVpammLastPrice0128[hookAt][pid] != 0;
    return (
        require_uint256(stored ? ghostVpammLastPrice0128[hookAt][pid] : ghostVpammReserve0128[hookAt][pid]),
        require_uint256(stored ? ghostVpammLastPrice1128[hookAt][pid] : ghostVpammReserve1128[hookAt][pid])
    );
}

// _requireOnPrice: the two cross products differ by less than the larger reference reserve
function vpammRequireOnPriceCVL(mathint a0, mathint a1, mathint p0, mathint p1) {
    if (p0 == 0 && p1 == 0) {
        return;
    }
    mathint left = a0 * p1;
    mathint right = a1 * p0;
    mathint skew = left > right ? left - right : right - left;
    mathint allowed = p0 > p1 ? p0 : p1;
    if (skew >= allowed) {
        revert("vpAMM__SliceOffPrice");
    }
}

// _requireBalanced
function vpammRequireBalancedCVL(mathint reserve0, mathint reserve1) {
    if ((reserve0 == 0) != (reserve1 == 0)) {
        revert("vpAMM__ReservesUnbalanced");
    }
}

function vpammDepositCVL(address hookAt, PoolIdLibrary.PoolKey key, uint256 amount0, uint256 amount1) {
    bytes32 pid = ghostPoolManagerPoolId(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    vpammRequireLedgerCVL(hookAt, pid);
    // toUint128 on both amounts, then the int128 cast of the event's amounts
    if (amount0 > VPAMM_MAX_INT128() || amount1 > VPAMM_MAX_INT128()) {
        revert("vpAMM SafeCast");
    }
    bool stored = ghostVpammLastPrice0128[hookAt][pid] != 0;
    vpammRequireOnPriceCVL(amount0, amount1,
        stored ? ghostVpammLastPrice0128[hookAt][pid] : ghostVpammReserve0128[hookAt][pid],
        stored ? ghostVpammLastPrice1128[hookAt][pid] : ghostVpammReserve1128[hookAt][pid]);
    mathint n0 = ghostVpammReserve0128[hookAt][pid] + amount0;
    mathint n1 = ghostVpammReserve1128[hookAt][pid] + amount1;
    if (n0 > max_uint128 || n1 > max_uint128) {
        revert("vpAMM checked addition");
    }
    vpammRequireBalancedCVL(n0, n1);
    ghostVpammReserve0128[hookAt][pid] = n0;
    ghostVpammReserve1128[hookAt][pid] = n1;
    if (n0 >= VPAMM_DUST_CVL() && n1 >= VPAMM_DUST_CVL()) {
        ghostVpammLastPrice0128[hookAt][pid] = 0;
        ghostVpammLastPrice1128[hookAt][pid] = 0;
    }
}

// The ledger falls, then each leg burns the hook's claim and takes it to the core, which nets the hook's delta to zero
function vpammWithdrawCVL(address hookAt, address core, PoolIdLibrary.PoolKey key, uint256 amount0, uint256 amount1) {
    bytes32 pid = ghostPoolManagerPoolId(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    vpammRequireLedgerCVL(hookAt, pid);
    mathint r0 = ghostVpammReserve0128[hookAt][pid];
    mathint r1 = ghostVpammReserve1128[hookAt][pid];
    // toUint128 on both amounts, then the int128 cast of the event's amounts
    if (amount0 > VPAMM_MAX_INT128() || amount1 > VPAMM_MAX_INT128()) {
        revert("vpAMM SafeCast");
    }
    vpammRequireOnPriceCVL(amount0, amount1, r0, r1);
    if (amount0 > r0 || amount1 > r1) {
        revert("vpAMM checked subtraction");
    }
    mathint n0 = r0 - amount0;
    mathint n1 = r1 - amount1;
    vpammRequireBalancedCVL(n0, n1);
    ghostVpammReserve0128[hookAt][pid] = n0;
    ghostVpammReserve1128[hookAt][pid] = n1;
    if ((n0 < VPAMM_DUST_CVL() || n1 < VPAMM_DUST_CVL()) && r0 != 0 && ghostVpammLastPrice0128[hookAt][pid] == 0) {
        ghostVpammLastPrice0128[hookAt][pid] = r0;
        ghostVpammLastPrice1128[hookAt][pid] = r1;
    }
    address pm = ghostVpammPoolManager;
    takePoolManagerCVL(pm, hookAt, key.currency0, core, amount0);
    accountDeltaPoolManagerCVL(pm, hookAt, key.currency0, amount0);
    takePoolManagerCVL(pm, hookAt, key.currency1, core, amount1);
    accountDeltaPoolManagerCVL(pm, hookAt, key.currency1, amount1);
}

// _exchange: prices the swap on the ledger, rounding for the pool, and moves it. A negative amountSpecified is an
// exact input. Returns the input taken and the output paid.
function vpammExchangeCVL(address hookAt, bytes32 pid, bool zeroForOne, int256 amountSpecified)
    returns (uint256, uint256) {
    vpammRequireLedgerCVL(hookAt, pid);
    mathint reserveIn = zeroForOne ? ghostVpammReserve0128[hookAt][pid] : ghostVpammReserve1128[hookAt][pid];
    mathint reserveOut = zeroForOne ? ghostVpammReserve1128[hookAt][pid] : ghostVpammReserve0128[hookAt][pid];
    mathint specified = amountSpecified < 0 ? 0 - amountSpecified : to_mathint(amountSpecified);
    uint256 inAmount;
    uint256 outAmount;
    if (amountSpecified < 0) {
        if (reserveIn == 0 || reserveOut == 0) {
            revert("vpAMM__InsufficientReserves");
        }
        if (reserveIn + specified > max_uint256) {
            revert("vpAMM checked addition");
        }
        require(inAmount == specified, "SAFE: binds the input to the amount the caller fixed");
        require(outAmount == mulDivDownCVL(require_uint256(reserveOut), require_uint256(specified),
            require_uint256(reserveIn + specified)), "SAFE: binds the output to amountOut's floor");
    } else {
        if (reserveIn == 0 || specified >= reserveOut) {
            revert("vpAMM__InsufficientReserves");
        }
        require(outAmount == specified, "SAFE: binds the output to the amount the caller fixed");
        require(inAmount == mulDivUpCVL(require_uint256(reserveIn), require_uint256(specified),
            require_uint256(reserveOut - specified)), "SAFE: binds the input to amountIn's ceiling");
    }
    mathint newIn = reserveIn + inAmount;
    mathint newOut = reserveOut - outAmount;
    // toUint128 on the new input reserve, then the int128 casts of both returned legs
    if (newIn > max_uint128 || inAmount > VPAMM_MAX_INT128() || outAmount > VPAMM_MAX_INT128()) {
        revert("vpAMM SafeCast");
    }
    ghostVpammReserve0128[hookAt][pid] = zeroForOne ? newIn : newOut;
    ghostVpammReserve1128[hookAt][pid] = zeroForOne ? newOut : newIn;
    return (inAmount, outAmount);
}
