// The setup of the rules that bound a forward fill's FT per net dollar, over the mint price's setup and the live street
// price view of harnesses/otc_rate/; its name sorts after the slice's definitions, whose alias its entries read.

import "MetaVifi_otc_slice_definitions_door_mint.spec";

methods {
    function _OtcSlice.liveStreetPriceOf(bytes32) external returns (uint256) envfree;
}

// The net dollars of a forward fill in WAD, the USDC filled less the fee OtcLib._bookForward takes, rounded up.
function otcForwardNetWadCVL(mathint filled, mathint gamma) returns mathint {
    mathint fee = (filled * gamma + 10^18 - 1) / 10^18;
    return (filled - fee) * OTC_USDC_TO_WAD();
}
