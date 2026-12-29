// One exit after registration, and the escrow a conversion could move. Own file: its first rule is expected to fail.

import "MetaVifi_exit_out_slice_excess.spec";
import "../setup/math/MetaVifi_exit_out_slice_excess_point_definitions.spec";

// --- high_level ---

// MV-HL-128d: from one real start, an exit raises the convertible escrow by its rounding at most.
// UNSAFE: one currency as its registration leaves it, and one exit that pays 998 USDC; we lose other starts
rule hlMvAnExitNeverRaisesTheConvertibleExcessFromOneStart(env e, bytes32 id, bytes data, uint256 rrMax) {
    setupVarqExitExcessPoint(e, id, data);
    // (config: config.toml core.rr_max)
    require(rrMax == 1500000000000000000, "SCOPE: the reserve-ratio cap of 1.5 the deployment's config sets");
    mathint before = convertibleExcess(id, rrMax);
    mathint redemptionBefore = ghostERC20TotalSupply256[_VarqExit.rtOf(id)] / 10^12;
    mathint escrowBefore = _VarqExit.sUOf(id);

    _VarqExit.contraction(e, id, require_int256(MV_EXIT_POINT_USDC_OUT()), data);
    mvExitPointAnswers(e, id);

    mathint after = convertibleExcess(id, rrMax);
    mathint slack = exitRoundingSlack(id, redemptionBefore, escrowBefore);
    assert(after <= before + slack, "the escrow a conversion could move grows by the exit's rounding at most");
}

// --- reachability ---

// MV-RC-76c: a 998 USDC exit can raise the convertible escrow from 25,000 to 25,500 USDC.
// UNSAFE: one currency as its registration leaves it, and one exit that pays 998 USDC; we lose other starts
rule rcMvAnExitCanRaiseTheConvertibleExcessByFiveHundredDollars(env e, bytes32 id, bytes data, uint256 rrMax) {
    setupVarqExitExcessPoint(e, id, data);
    // (config: config.toml core.rr_max)
    require(rrMax == 1500000000000000000, "SCOPE: the reserve-ratio cap of 1.5 the deployment's config sets");
    mathint before = convertibleExcess(id, rrMax);

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _VarqExit.contraction(e, id, require_int256(MV_EXIT_POINT_USDC_OUT()), data);
    mvExitPointAnswers(e, id);

    satisfy(before == 25000000000 && convertibleExcess(id, rrMax) == 25500000000
        && to_mathint(ftIn) == MV_EXIT_POINT_FIAT_IN() && to_mathint(usdcOut) == MV_EXIT_POINT_USDC_OUT()
        && _VarqExit.sUOf(id) == 99000000000
        && ghostERC20TotalSupply256[_VarqExit.rtOf(id)] == 49000000000000000000000,
        "the exit burns 1,000 USDC of escrow and the escrow a conversion could move grows by 500 USDC");
}
