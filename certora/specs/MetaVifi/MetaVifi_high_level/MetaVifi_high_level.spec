// Headroom at an expansion, and the float the core may deploy or draw. Own file: by topic only; other files import its rules.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-02: an expansion never lowers headroom at a books' rate up to the oracle's, save lambda rounding to one.
// NOTE: Proved over its two sizing steps; its reach is witnessed at one point inside every core invariant.
rule hlMvExpansionAtOrBelowOracleRateNeverLowersHeadroom(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);

    mathint oracleRate = ghostOgCvlRate256[ghostMvOneCurrencyRateSource][id];
    bool atOrBelowOracleRate = ghostERC20TotalSupply256[ghostMvOneCurrencyFt] * WAD_MV_CVL()
        <= oracleRate * ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint headroomBefore = MV_HEADROOM();

    _MetaVifi.expansion(e, id, amount, recipient, data);

    mathint headroomAfter = MV_HEADROOM();
    assert(atOrBelowOracleRate => headroomAfter >= headroomBefore,
        "a mint with pR at most oR never lowers the vault's headroom");
}

// MV-HL-03: a contraction never lowers pR, the FT supply over the RT supply.
// NOTE: Proved per exit; the function's supply moves read by script; the join is an argument the prover did not check.
// PROVED: hlMvTheExactInExitBookStepNeverLowersProtocolRate, hlMvTheExactOutExitBookStepNeverLowersProtocolRate
rule hlMvContractionNeverLowersProtocolRate(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifiValidState(e);

    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint fiatSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionSupplyAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    assert(fiatSupplyAfter * redemptionSupplyBefore >= fiatSupplyBefore * redemptionSupplyAfter,
        "an exit never leaves less FT behind each RT");
}

// MV-HL-08: with its libraries running as written, deployable float never exceeds unreserved float.
rule hlMvDeployableFloatStaysWithinTheUnreservedFloat(env e) {
    setupMetaVifiValidState(e);

    uint256 deployable = _MetaVifi.deployableFloat(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    mathint unreserved = drawCeiling > ghostMvAResU256 ? drawCeiling - ghostMvAResU256 : 0;
    assert(deployable <= unreserved, "the deployable float stays within the unreserved float");
}

// MV-HL-09: with its libraries running as written, the draw ceiling never exceeds the float.
rule hlMvDrawCeilingStaysWithinTheFloat(env e) {
    setupMetaVifiValidState(e);

    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    assert(drawCeiling <= ghostMvAU256, "the draw ceiling stays within the float");
}

// MV-HL-10: with its libraries running as written, a loss of the whole float zeroes the draw ceiling.
rule hlMvLossOfTheWholeFloatZeroesTheDrawCeiling(env e) {
    setupMetaVifiValidState(e);

    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    uint256 drawCeiling = _MetaVifi.maxDraw(e);

    assert(residual >= ghostMvAU256 => drawCeiling == 0, "a loss of the whole float leaves nothing to draw");
}

// MV-HL-17: an excess headroom conversion moves exactly the escrow over its cap to the hub, RT supply unchanged.
// NOTE: Proved with the libraries running as written, not summarized.
rule hlMvConvertMovesExactlyTheExcess(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    mathint supplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint flooredSupply = supplyBefore / USDC_TO_WAD_MV_CVL();
    mathint keep = (_MetaVifi.rrMax() * flooredSupply + WAD_MV_CVL() - 1) / WAD_MV_CVL();
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;

    _MetaVifi.convertExcessHeadroom(e, id);

    assert(ghostMvOneCurrencySU256 == keep, "the conversion keeps exactly the escrow its cap retains");
    assert(ghostMvOneCurrencyHU256 - hubBefore == escrowBefore - keep, "it moves the rest of the escrow into the hub");
    assert(ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == supplyBefore, "the redemption supply does not move");
}

// The most a depth addition's two floored legs and its mint's two floored rates can lose, all in WAD units, which is
// the oracle rate, the dollars added and their fiat at that rate, and one for the ceiling.
definition DEPTH_ROUNDING_BOUND_MV(mathint oR, mathint deltaU) returns mathint =
    oR + deltaU * (WAD_MV_CVL() + oR) / WAD_MV_CVL() + 1;

// MV-RC-30: a depth addition over the RT supply can carry the books' rate past the oracle's beyond rounding.
// NOTE: The oracle rate is fresh, as the mint reads it; rounding is the most its floored FT, RT and two rates can lose.
rule rcMvDepthAdditionPassesTheOracleRateByMoreThanRounding(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    address source = ghostMvOneCurrencyRateSource;
    mathint oR = ghostOgCvlRate256[source][id];
    require(!ogIsStaleCVL(source, id, e), "SCOPE: a fresh oracle rate, which the mint's funding rate reads");
    mathint f0 = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint r0 = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    require(f0 * WAD_MV_CVL() <= oR * r0, "SCOPE: the protocol rate at or below the oracle rate before the call");
    mathint deltaU = usdcFromHub * USDC_TO_WAD_MV_CVL();
    mathint bound = DEPTH_ROUNDING_BOUND_MV(oR, deltaU);

    _MetaVifi.addDepth(e, id, usdcFromHub);

    mathint f1 = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint r1 = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    satisfy(deltaU > r0 && f1 * WAD_MV_CVL() > oR * r1 + bound,
        "a depth addition above the redemption supply can pass the oracle rate by more than its legs' rounding");
}

