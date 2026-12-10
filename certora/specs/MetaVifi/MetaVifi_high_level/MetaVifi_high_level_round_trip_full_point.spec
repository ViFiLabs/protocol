import "../setup/math/MetaVifi_contraction_full_point_answers.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// The escrow a conversion moves to the hub: the escrow above ceil(rrMax times the redemption supply in USDC units,
// over one in WAD), the keep AirlockLib.convertExcessHeadroom computes, or nothing.
function mvConvertibleExcess() returns mathint {
    mathint redemptionUsd = ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    mathint retained = (_MetaVifi.rrMax() * redemptionUsd + WAD_MV_CVL() - 1) / WAD_MV_CVL();
    return ghostMvOneCurrencySU256 > retained ? ghostMvOneCurrencySU256 - retained : 0;
}

// The single lanes' full point and the inputs of its contraction of one FT exact in, as the point's rows take them.
function requireTheRoundTripsFullPoint(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the scene's one currency");
    require(amount == -1000000000000000000, "SCOPE: one FT exact in (a negative amount is exact in)");
    require(data.length == 0, "SCOPE: no callback data");
    require(recipient != _MetaVifi && recipient != _MetaVifi.poolManager() && recipient != 0,
        "SCOPE: a recipient outside the core and the PoolManager");
    require(e.msg.sender != _MetaVifi, "SCOPE: a caller outside the core");
    mvSwapDoorPinFullPoint(e);
    require(ghostOptimalR(1000000000000000000, 49999999999999999999999, 3322499999999999999999992,
        1329000000000000000000) == 716614711610956,
        "PROVED: exitMathOptimalRAtTheSingleContractionPointIsTheCodesSize");
}

// The round trip: the contraction with the point's answers pinned after it, the conversion, then the contraction's
// USDC expanded back, exact in.
function mvRunTheRoundTrip(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _MetaVifi.contraction(e, id, amount, recipient, data);
    mvContractionAnswersAtTheFullPoint(e, recipient, 47578200681319834, 716000000000000,
        645843187052842777622979485864, 41966);
    _MetaVifi.convertExcessHeadroom(e, id);
    _MetaVifi.expansion(e, id, require_int256(0 - usdcOut), recipient, data);
}

// --- high_level ---

// MV-HL-71: a conversion between a contraction and an expansion of its dollars moves at most the prior excess.
// NOTE: Read at one point at loop bound 1, no loop on the path: one FT exact in, the conversion, its USDC back in.
rule hlMvAConversionInARoundTripMovesAtMostThePriorExcess(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    requireTheRoundTripsFullPoint(e, id, amount, recipient, data);
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint priorExcess = mvConvertibleExcess();

    mvRunTheRoundTrip(e, id, amount, recipient, data);

    assert(ghostMvOneCurrencyHU256 <= hubBefore + priorExcess,
        "the hub gains at most the escrow the cap left free before the exit");
}

// --- reachability ---

// MV-RC-81: a conversion between a contraction and an expansion of its dollars can exceed the prior excess.
// NOTE: The witness is found at one point at loop bound 1: one FT exact in, the conversion, its USDC back in.
rule rcMvAConversionInARoundTripCanExceedThePriorExcess(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    requireTheRoundTripsFullPoint(e, id, amount, recipient, data);
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint priorExcess = mvConvertibleExcess();

    mvRunTheRoundTrip(e, id, amount, recipient, data);

    satisfy(ghostMvOneCurrencyHU256 > hubBefore + priorExcess,
        "the round trip can hand the hub escrow the cap held before the exit");
}
