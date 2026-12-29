// A payout's venue funding in one step, from venues that pay exactly their ask. Own file: only custody runs import it.

import "MetaVifi_ayc_fund_exactly_paid_fact_definitions.spec";

methods {
    // UNSAFE: every venue pays exactly its ask, and no venue's own books move
    function AycLib.fund(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address usdc,
        uint256 amount) external returns (uint256) => mvFundExactlyPaidCVL(usdc, amount);
}

// The core's USDC, both watermarks and the charge take any values the proved fact allows. With no venue listed the
// code returns 0 and the payout's transfer fails, so no returning path is lost here.
// NOTE: The watermarks move in their ghosts only, so a later read of the stored ones would cut the path. No payer
// reads a watermark after its funding.
function mvFundExactlyPaidCVL(address usdc, uint256 amount) returns uint256 {
    mathint held = balanceOfERC20CVL(usdc, currentContract);
    if (held >= to_mathint(amount)) {
        return 0;
    }
    mathint marks = ghostMvAycMarked256[ghostMvVenueOne] + ghostMvAycMarked256[ghostMvVenueTwo];
    uint256 credited;
    uint256 charged;
    uint256 markOne;
    uint256 markTwo;
    bool paid = mintERC20CVL(usdc, currentContract, credited);
    ghostMvAycMarked256[ghostMvVenueOne] = markOne;
    ghostMvAycMarked256[ghostMvVenueTwo] = markTwo;
    require(MV_FUND_KEEPS_USDC_AND_WATERMARKS(amount, held, marks, held + credited, markOne + markTwo, charged),
        "PROVED: utMvAnExactlyPaidFundingKeepsUsdcAndWatermarksButItsCharge");
    return charged;
}
