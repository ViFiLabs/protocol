// Which way a core sale or buy of RT moves the vpAMM price. Own file: the key harness, for the pool id.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/tokens/safe_erc20.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";

using VARQLibDeltaKeyHarness as _VarqPrice;

methods {
    function _VarqPrice.poolManagerAddress() external returns (address) envfree;
    function _VarqPrice.vpammLeg0Of(bytes32) external returns (address) envfree;
    function _VarqPrice.vpammLeg1Of(bytes32) external returns (address) envfree;
    function _VarqPrice.ftOf(bytes32) external returns (address) envfree;
    function _VarqPrice.rtOf(bytes32) external returns (address) envfree;
    function _VarqPrice.ftIsCurrency0Of(bytes32) external returns (bool) envfree;
    function _VarqPrice.vpammTickSpacingOf(bytes32) external returns (int24) envfree;
    function _VarqPrice.vpammHooksOf(bytes32) external returns (address) envfree;
    function _VarqPrice.vpammFeeOf(bytes32) external returns (uint24) envfree;
}

// The registration's key checks (AirlockLib._checkKeys): FT and RT sorted with the fiat-first flag, and the vpAMM
// hook, whose permissions return the before swap delta alone; the PoolManager is a contract apart from the core.
function requireVarqPriceKey(bytes32 id) {
    address ft = _VarqPrice.ftOf(id);
    address rt = _VarqPrice.rtOf(id);
    address lo = ft < rt ? ft : rt;
    address hi = ft < rt ? rt : ft;
    require(_VarqPrice.vpammLeg0Of(id) == lo && _VarqPrice.vpammLeg1Of(id) == hi
        && _VarqPrice.ftIsCurrency0Of(id) == (lo == ft),
        "TRUSTED: registration checks the pool key against the tokens");
    require(to_mathint(_VarqPrice.vpammHooksOf(id)) % 16 == 8,
        "TRUSTED: the vpAMM hook's flags return the before swap delta alone");
    address pm = _VarqPrice.poolManagerAddress();
    setupPoolManager(pm);
    require(pm != _VarqPrice, "SAFE: the PoolManager is a contract apart from the core");
}

// The vpAMM pool the currency's key names.
function varqPricePid(bytes32 id) returns bytes32 {
    return ghostPoolManagerPoolId(_VarqPrice.vpammLeg0Of(id), _VarqPrice.vpammLeg1Of(id),
        _VarqPrice.vpammFeeOf(id), _VarqPrice.vpammTickSpacingOf(id), _VarqPrice.vpammHooksOf(id));
}

// The hook's live fiat reserve of that pool; RT's price in FT is this over the redemption reserve.
function varqPriceFtReserve(bytes32 id) returns mathint {
    address hookAt = _VarqPrice.vpammHooksOf(id);
    return _VarqPrice.ftIsCurrency0Of(id)
        ? ghostVpammReserve0128[hookAt][varqPricePid(id)] : ghostVpammReserve1128[hookAt][varqPricePid(id)];
}

// The hook's live redemption reserve of that pool.
function varqPriceRtReserve(bytes32 id) returns mathint {
    address hookAt = _VarqPrice.vpammHooksOf(id);
    return _VarqPrice.ftIsCurrency0Of(id)
        ? ghostVpammReserve1128[hookAt][varqPricePid(id)] : ghostVpammReserve0128[hookAt][varqPricePid(id)];
}

// MV-HL-300: selling RT on the vpAMM never raises RT's price in FT.
// NOTE: The two prices are compared by cross multiplying the reserves before and after.
rule hlMvSellingRedemptionOnTheVpammNeverRaisesItsPrice(env e, bytes32 id, uint256 rIn) {
    requireVarqPriceKey(id);
    mathint ftBefore = varqPriceFtReserve(id);
    mathint rtBefore = varqPriceRtReserve(id);

    _VarqPrice.swapRForF(e, id, rIn);

    assert(varqPriceFtReserve(id) * rtBefore <= ftBefore * varqPriceRtReserve(id),
        "selling RT cannot make RT dearer in FT");
}

// MV-HL-301: buying RT on the vpAMM never lowers RT's price in FT.
rule hlMvBuyingRedemptionOnTheVpammNeverLowersItsPrice(env e, bytes32 id, uint256 rOut, uint256 maxFIn) {
    requireVarqPriceKey(id);
    mathint ftBefore = varqPriceFtReserve(id);
    mathint rtBefore = varqPriceRtReserve(id);

    _VarqPrice.swapFForRExactOut(e, id, rOut, maxFIn);

    assert(varqPriceFtReserve(id) * rtBefore >= ftBefore * varqPriceRtReserve(id),
        "a purchase of RT cannot make it cheaper");
}
