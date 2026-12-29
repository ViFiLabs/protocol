// A payout's venue funding in one step, any charge. Own file: only the venue loss rules' light runs import it.

import "MetaVifi_venue_loss_past_float.spec";

methods {
    // UNSAFE: a payout moves no venue's own books and no watermark; the rules here read neither
    function AycLib.fund(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address usdc,
        uint256 amount) external returns (uint256) => mvFundChargedTopUpCVL(usdc, amount);
}

// The charge goes on the call's venue loss record, beside the float it is booked against. With no venue listed the
// code returns 0 and the payout's transfer fails, so no returning path is lost here.
function mvFundChargedTopUpCVL(address usdc, uint256 amount) returns uint256 {
    uint256 idle = balanceOfERC20CVL(usdc, currentContract);
    if (idle >= amount) {
        return 0;
    }
    uint256 credited;
    uint256 charged;
    require(idle + credited >= to_mathint(amount),
        "UNSAFE: the venues' payments cover the payout; MV-HL-365 proves it for one or two venues");
    bool paid = mintERC20CVL(usdc, currentContract, credited);
    ghostMvVenueLoss = ghostMvVenueLoss + charged;
    ghostMvVenueLossFree = ghostMvAU256 > ghostMvAResU256 ? ghostMvAU256 - ghostMvAResU256 : 0;
    return charged;
}
