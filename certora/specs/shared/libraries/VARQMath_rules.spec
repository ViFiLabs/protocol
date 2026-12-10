// VARQMath's fundedR rule with no methods entry, shared by its summary and by the lemma on the real library.

import "../math.spec";

// The fixed point unit of the library, WAD
definition WAD_VARQMATH() returns mathint = 10^18;

// The redemption tokens the fixed library issues for deltaU; it reverts where the library's checked sum overflows
function fundedRRuleVARQMathCVL(uint256 deltaU, uint256 lam, uint256 budget, uint256 sR) returns uint256 {
    uint256 funded = deltaU < sR ? deltaU : sR;
    if (to_mathint(lam) <= WAD_VARQMATH()) {
        return require_uint256(to_mathint(deltaU) - to_mathint(mulDivUpCVL(funded,
            require_uint256(WAD_VARQMATH() - lam), require_uint256(WAD_VARQMATH()))));
    }
    uint256 subsidy = mulDivDownCVL(funded, require_uint256(lam - WAD_VARQMATH()), require_uint256(WAD_VARQMATH()));
    mathint capped = subsidy < budget ? subsidy : budget;
    if (to_mathint(deltaU) + capped > max_uint256) {
        revert("the subsidized sum overflows");
    }
    return require_uint256(to_mathint(deltaU) + capped);
}
