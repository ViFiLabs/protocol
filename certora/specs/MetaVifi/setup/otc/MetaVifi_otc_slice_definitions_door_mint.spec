// The setup of the rules that weigh a forward fill against the mint price, over the band's setup and the mint
// price view of harnesses/otc_mint/; its name sorts after the slice's definitions, whose alias its entries read.

import "MetaVifi_otc_slice_definitions_band.spec";

methods {
    function _OtcSlice.mintPriceOf(bytes32) external returns (uint256) envfree;
}

// OtcLib's band between the block's street price and the live one, in bps over OTC_BPS() (OtcLib.TAU_BPS).
definition OTC_TAU_BPS() returns mathint = 10;
