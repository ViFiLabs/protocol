// The setup of the round trip that rests on the street price alone: the free clips' setup, with the desk's standing
// read and floor read answered free as well, and mulDiv's quotients as one free answer per input.

import "MetaVifi_otc_slice_definitions_free_clip.spec";

methods {
    // SAFE: a view read; with both clips free a fill takes from it only whether it computes, so any answer covers it
    function OtcLib._standing(address, mapping(bytes32 => DataTypes.Currency) storage, bytes32) internal
        returns (OtcLib.Standing memory) => otcStandingFreeCVL();

    // SAFE: a view read that only bounds the forward fill's size, so any answer covers it
    function OtcLib._floorZF(DataTypes.Currency storage, uint256) internal returns (uint256) => NONDET;
}

// The desk's standing: any record.
function otcStandingFreeCVL() returns OtcLib.Standing {
    OtcLib.Standing s;
    return s;
}

// Selling an amount at one price and buying back at most what it gave, at a price no lower, returns at most the
// amount: sold is what the sale gives, back what the way back returns.
definition OTC_BACK_RETURNS_NO_MORE(mathint amount, mathint sellPrice, mathint returned, mathint backPrice,
    mathint sold, mathint back) returns bool =
    backPrice > 0 && sellPrice <= backPrice && returned <= sold => back <= amount;

// One quotient per input and rounding, the same each time the code asks for it.
persistent ghost ghostOtcQuotient(uint256, uint256, uint256, bool) returns uint256 {
    // PROVED: hlMvSellingAndBuyingBackAtNoLowerAPriceReturnsNoMore
    axiom forall uint256 amount. forall uint256 sellPrice. forall uint256 returned. forall uint256 backPrice.
        OTC_BACK_RETURNS_NO_MORE(amount, sellPrice, returned, backPrice,
            ghostOtcQuotient(amount, sellPrice, 10^18, false), ghostOtcQuotient(returned, 10^18, backPrice, false));
}

// One rounded-up quotient per input, the same each time the code asks for it.
persistent ghost ghostOtcCeilQuotient(uint256, uint256) returns uint256;
