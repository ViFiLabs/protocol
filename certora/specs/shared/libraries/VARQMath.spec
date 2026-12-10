// VARQMath's swap sizing: grossUp and fundedR (the fixed rule) exact, netForFtOut free but deterministic per input.

import "../math.spec";
import "VARQMath_rules.spec";

methods {
    // SAFE: the least gross amount, net over one minus gamma rounded up, exactly; it reverts as the library does
    function VARQMath.grossUp(uint256 net, uint256 gamma) internal returns (uint256) => grossUpVARQMathCVL(net, gamma);

    // SAFE: lam up to the pre-trade supply, then par, the subsidy capped at budget; it reverts as the library does
    function VARQMath.fundedR(uint256 deltaU, uint256 lam, uint256 budget, uint256 sR) internal returns (uint256)
        => fundedRVARQMathCVL(deltaU, lam, budget, sR);

    // UNSAFE: a fixed but free function of the inputs; its products' overflow and zero divisor are answered
    function VARQMath.netForFtOut(uint256 ftOut, uint256 oR, uint256 lam, uint256 budget, uint256 sR, uint256 xR,
        uint256 yF) internal returns (uint256) => netForFtOutVARQMathCVL(ftOut, oR, lam, budget, sR, xR, yF);
}

// Calls the summaries answered, so a sanity rule can show they reached the bytecode
persistent ghost mathint ghostVARQMathHits;

// The net USDC netForFtOut returns for each input
persistent ghost ghostNetForFtOut(uint256, uint256, uint256, uint256, uint256, uint256, uint256) returns uint256;

function grossUpVARQMathCVL(uint256 net, uint256 gamma) returns uint256 {
    ghostVARQMathHits = ghostVARQMathHits + 1;
    if (to_mathint(gamma) > WAD_VARQMATH()) {
        revert("the fee rate above one underflows");
    }
    return mulDivUpCVL(net, require_uint256(WAD_VARQMATH()), require_uint256(WAD_VARQMATH() - gamma));
}

function fundedRVARQMathCVL(uint256 deltaU, uint256 lam, uint256 budget, uint256 sR) returns uint256 {
    ghostVARQMathHits = ghostVARQMathHits + 1;
    return fundedRRuleVARQMathCVL(deltaU, lam, budget, sR);
}

function netForFtOutVARQMathCVL(uint256 ftOut, uint256 oR, uint256 lam, uint256 budget, uint256 sR, uint256 xR,
    uint256 yF) returns uint256
{
    ghostVARQMathHits = ghostVARQMathHits + 1;
    return ghostNetForFtOut(ftOut, oR, lam, budget, sR, xR, yF);
}
