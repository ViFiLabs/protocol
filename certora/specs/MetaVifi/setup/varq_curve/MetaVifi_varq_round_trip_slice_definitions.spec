// The setup of the round trip slice: a purchase of fiat tokens and their sale on one currency of any state.

import "MetaVifi_varq_round_trip_roundings_definitions.spec";
import "../../../shared/models/PoolManager_cvl.spec";
// The scene compiles no core and no door of it changes liquidity: the PoolManager model's removal tie reads none.
import "../../../shared/models/PoolManager_removal_tie_none.spec";

using VARQCurveSliceHarness as _VarqCurve;

methods {
    function _VarqCurve.expansion(bytes32, int256, address) external returns (uint256, uint256);
    function _VarqCurve.contraction(bytes32, int256, bytes) external returns (uint256, uint256);
    function _VarqCurve.protocolRateOf(bytes32) external returns (uint256) envfree;
    function _VarqCurve.poolManagerOf() external returns (address) envfree;
    function _VarqCurve.fiatTokenOf(bytes32) external returns (address) envfree;
    function _VarqCurve.redemptionTokenOf(bytes32) external returns (address) envfree;
    function _VarqCurve.rateSourceOf(bytes32) external returns (address) envfree;
    function _VarqCurve.gammaOf(bytes32) external returns (uint256) envfree;
    function _VarqCurve.ftIsCurrency0Of(bytes32) external returns (bool) envfree;
    function _VarqCurve.isTerminated(bytes32) external returns (bool) envfree;
    function _VarqCurve.forwardPriceOf(bytes32) external returns (uint128) envfree;
    function _VarqCurve.reversePriceOf(bytes32) external returns (uint128) envfree;
    function _VarqCurve.vpammCurrency0Of(bytes32) external returns (address) envfree;
    function _VarqCurve.vpammCurrency1Of(bytes32) external returns (address) envfree;
    function _VarqCurve.vpammHooksOf(bytes32) external returns (address) envfree;
}

// The redemption tokens the purchase sold into the pool and the fiat tokens the pool paid for them.
persistent ghost mathint ghostMvTripSold;
persistent ghost mathint ghostMvTripPaid;

// The fiat tokens the pool charged for the exit's buyback.
persistent ghost mathint ghostMvTripCharged;

// The sale's direction and pool, and the ledger it left.
persistent ghost bool ghostMvTripZeroForOne;
persistent ghost bytes32 ghostMvTripPool;
persistent ghost mathint ghostMvTripReserve0;
persistent ghost mathint ghostMvTripReserve1;

// The quotient mulDiv returns for each product, divisor and rounding, so equal divisions have one answer.
persistent ghost ghostMvTripQuotient(mathint, mathint, bool) returns uint256;

// One live currency's vpAMM pool as the deployment runs it, with the OTC desk off, inside the core's open lock.
function setupMvVarqRoundTrip(bytes32 id) {
    address pm = _VarqCurve.poolManagerOf();
    address ft = _VarqCurve.fiatTokenOf(id);
    address rt = _VarqCurve.redemptionTokenOf(id);
    bool ftIsCurrency0 = _VarqCurve.ftIsCurrency0Of(id);
    require(_VarqCurve.forwardPriceOf(id) == 0 && _VarqCurve.reversePriceOf(id) == 0,
        "SCOPE: the OTC desk off, its two door prices at zero");
    require(!_VarqCurve.isTerminated(id), "SCOPE: a live currency, as the core's doors require");
    require(ft != rt && ft != pm && rt != pm && ft != _VarqCurve && rt != _VarqCurve && pm != _VarqCurve,
        "TRUSTED: the factory makes both legs fresh and the deployment its own PoolManager");
    require(ftIsCurrency0
        ? _VarqCurve.vpammCurrency0Of(id) == ft && _VarqCurve.vpammCurrency1Of(id) == rt
        : _VarqCurve.vpammCurrency0Of(id) == rt && _VarqCurve.vpammCurrency1Of(id) == ft,
        "TRUSTED: registration keys the vpAMM pool on the two legs, in the order ftIsCurrency0 names");
    require(to_mathint(_VarqCurve.vpammHooksOf(id)) % 16 == 8,
        "TRUSTED: the vpAMM hook's flags return the before swap delta alone");
    require(ghostPoolManagerUnlocked[pm],
        "SCOPE: inside the core's open lock, which the core requires before either trade");
    require(ghostMvTripSold == 0 && ghostMvTripPaid == 0 && ghostMvTripCharged == 0,
        "SAFE: the records of this trip's swaps start empty");
}

// The oracle rate, inside the gate's admitted range and equal to the protocol rate.
function requireMvEqualRates(bytes32 id) {
    uint256 rate = ghostOgCvlRate256[_VarqCurve.rateSourceOf(id)][id];
    require(rate > MV_TRIP_WAD(), "PROVED: acceptedAndPendingRatesInsideTheAdmittedRange");
    require(_VarqCurve.protocolRateOf(id) == rate, "SCOPE: the oracle rate equal to the protocol rate");
}

// The vpAMM swap with a free unspecified leg, moving the hook's ledger by both legs. One fact of the constant product
// binds the legs: with the ledger as the first trade left it, buying back at least the redemption tokens sold charges
// at least the fiat tokens the sale paid. By arithmetic, with p <= y s / (x + s) paid for s sold into reserves (x, y),
// a buy back of q >= s charges at least (y - p) q / (x + s - q) >= y q / (x + s) >= p.
function mvTripSwapCVL(address pm, address caller, PoolIdLibrary.PoolKey key, Hooks.SwapParams params)
    returns BalanceDeltaLibrary.BalanceDelta {
    address hookAt = key.hooks;
    bytes32 pid = ghostPoolManagerPoolId(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    vpammRequireLedgerCVL(hookAt, pid);
    mathint reserve0 = ghostVpammReserve0128[hookAt][pid];
    mathint reserve1 = ghostVpammReserve1128[hookAt][pid];
    mathint reserveIn = params.zeroForOne ? reserve0 : reserve1;
    mathint reserveOut = params.zeroForOne ? reserve1 : reserve0;
    bool exactIn = params.amountSpecified < 0;
    mathint specified = exactIn ? 0 - params.amountSpecified : to_mathint(params.amountSpecified);
    if (reserveIn == 0 || (exactIn ? reserveOut == 0 : specified >= reserveOut)) {
        revert("vpAMM__InsufficientReserves");
    }
    mathint unspecified;
    mathint inAmount = exactIn ? specified : unspecified;
    mathint outAmount = exactIn ? unspecified : specified;
    require(unspecified >= 0 && outAmount < reserveOut,
        "SAFE: an input is never negative and an output stays under the reserve");
    // toUint128 on the new input reserve, then the int128 casts of both legs
    if (reserveIn + inAmount > max_uint128 || inAmount > VPAMM_MAX_INT128() || outAmount > VPAMM_MAX_INT128()) {
        revert("vpAMM SafeCast");
    }
    if (exactIn) {
        ghostMvTripSold = specified;
        ghostMvTripPaid = outAmount;
        ghostMvTripZeroForOne = params.zeroForOne;
        ghostMvTripPool = pid;
    } else {
        require(params.zeroForOne != ghostMvTripZeroForOne && pid == ghostMvTripPool
            && reserve0 == ghostMvTripReserve0 && reserve1 == ghostMvTripReserve1 && specified >= ghostMvTripSold
            => inAmount >= ghostMvTripPaid,
            "SAFE: by the constant product arithmetic above");
        ghostMvTripCharged = inAmount;
    }
    mathint newIn = reserveIn + inAmount;
    mathint newOut = reserveOut - outAmount;
    ghostVpammReserve0128[hookAt][pid] = params.zeroForOne ? newIn : newOut;
    ghostVpammReserve1128[hookAt][pid] = params.zeroForOne ? newOut : newIn;
    if (exactIn) {
        ghostMvTripReserve0 = ghostVpammReserve0128[hookAt][pid];
        ghostMvTripReserve1 = ghostVpammReserve1128[hookAt][pid];
    }
    mathint amount0 = params.zeroForOne ? 0 - inAmount : outAmount;
    mathint amount1 = params.zeroForOne ? outAmount : 0 - inAmount;
    accountDeltaPoolManagerCVL(pm, caller, key.currency0, amount0);
    accountDeltaPoolManagerCVL(pm, caller, key.currency1, amount1);
    BalanceDeltaLibrary.BalanceDelta delta;
    require(to_mathint(delta) == DELTA_WORD_BITOPS(amount0, amount1), "SAFE: binds the v4 packing of the legs");
    return delta;
}

// mulDiv's exact integer, bracketed by products; one answer per product, divisor and rounding.
function mvTripMulDivCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    // a factor equal to the divisor cancels: the other factor, with no remainder
    if (numerator == denominator) {
        return require_uint256(multiplier);
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result = ghostMvTripQuotient(product, denominator, roundingUp);
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}
