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
// hook, whose permissions take no swap delta; the PoolManager is a contract apart from the core.
function requireVarqPriceKey(bytes32 id) {
    address ft = _VarqPrice.ftOf(id);
    address rt = _VarqPrice.rtOf(id);
    address lo = ft < rt ? ft : rt;
    address hi = ft < rt ? rt : ft;
    require(_VarqPrice.vpammLeg0Of(id) == lo && _VarqPrice.vpammLeg1Of(id) == hi
        && _VarqPrice.ftIsCurrency0Of(id) == (lo == ft),
        "TRUSTED: registration checks the pool key against the tokens");
    require(!PM_HOOK_RETURNS_SWAP_DELTA(_VarqPrice.vpammHooksOf(id)),
        "TRUSTED: the vpAMM hook's flags return no swap delta");
    address pm = _VarqPrice.poolManagerAddress();
    setupPoolManager(pm);
    require(pm != _VarqPrice, "SAFE: the PoolManager is a contract apart from the core");
}

// The model's sqrt price of the vpAMM pool the currency's key names.
function varqPriceSqrt(bytes32 id) returns mathint {
    bytes32 pid = ghostPoolManagerPoolId(_VarqPrice.vpammLeg0Of(id), _VarqPrice.vpammLeg1Of(id),
        _VarqPrice.vpammFeeOf(id), _VarqPrice.vpammTickSpacingOf(id), _VarqPrice.vpammHooksOf(id));
    return ghostPoolManagerSqrtPriceX96[_VarqPrice.poolManagerAddress()][pid];
}

// MV-UT-231: a vpAMM sale of RT moves the pool's price only toward a lower price of RT in FT.
// NOTE: With FT as currency0 the sqrt price is RT per FT, so RT's price in FT falls as it rises.
rule utMvSellingRedemptionOnTheVpammNeverRaisesItsPrice(env e, bytes32 id, uint256 rIn) {
    requireVarqPriceKey(id);
    bool ftFirst = _VarqPrice.ftIsCurrency0Of(id);
    mathint before = varqPriceSqrt(id);

    _VarqPrice.swapRForF(e, id, rIn);

    mathint after = varqPriceSqrt(id);
    assert(ftFirst ? after >= before : after <= before, "selling RT cannot make RT dearer in FT");
}

// MV-UT-232: a vpAMM buy of RT moves the pool's price only toward a higher price of RT in FT.
rule utMvBuyingRedemptionOnTheVpammNeverLowersItsPrice(env e, bytes32 id, uint256 rOut, uint256 maxFIn) {
    requireVarqPriceKey(id);
    bool ftFirst = _VarqPrice.ftIsCurrency0Of(id);
    mathint before = varqPriceSqrt(id);

    _VarqPrice.swapFForRExactOut(e, id, rOut, maxFIn);

    mathint after = varqPriceSqrt(id);
    assert(ftFirst ? after <= before : after >= before, "a purchase of RT cannot make it cheaper");
}
