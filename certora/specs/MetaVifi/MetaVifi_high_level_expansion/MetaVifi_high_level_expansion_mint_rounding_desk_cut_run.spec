// The expansion's fiat mint with the desk's forward fill set by its price. Own file: that cut.

import "MetaVifi_high_level_expansion_mint_rounding.spec";

methods {
    // UNSAFE: a closed desk fills nothing, as the code; an open one fills freely, observer write and reverts dropped
    function OtcLib.tryForward(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => mvExpDeskOffFillCVL();
    function OtcLib.tryForwardExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => mvExpDeskOffFillCVL();
}

// NOTE: A zero forward price fills nothing in the code; an open desk's answer is free, and the rule asks nothing of it.
use rule hlMvAnExpansionWithTheDeskOffMintsItsFiatRoundedDown;

// The forward fill: nothing while the forward price is zero, otherwise any USDC taken and fiat delivered.
function mvExpDeskOffFillCVL() returns (uint256, uint256) {
    uint256 filled;
    uint256 ftOut;
    require(ghostMvOneOtcPremiumLimit128 == 0 => filled == 0 && ftOut == 0,
        "SAFE: a zero forward price fills nothing, as the code");
    return (filled, ftOut);
}
