// A close with no venue listed: its final mark, its loss figure and its pool pull answered without their code.

import "MetaVifi_nav_genesis_point_pins.spec";

methods {
    // UNSAFE: the close's final mark books no gain and no loss, as the code's does with no venue listed
    function WaterfallLib.markYield(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        mapping(address => uint256) storage, uint256 aU, uint256, address usdc, DataTypes.AycRegistry storage) external
        returns (uint256, uint256, uint256, uint256) => mvMarkWithNoVenueCVL(aU, usdc);

    // UNSAFE: no loss stands at the close, as in the start's books, which equal the core's idle USDC
    function WaterfallLib.residualAgainst(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        uint256 aU, uint256, uint256) external returns (uint256, uint256) => mvNoLossCVL(aU);

    // UNSAFE: the close pulls nothing out of the pool; what a pull redeems moves only between escrow and hub
    function AirlockLib.pullvpAMM(address, DataTypes.Currency storage, uint256) external
        returns (uint256, uint256) => mvNoPullCVL();
}

// The mark's four answers: no gain, the float it was given, no shortfall, and the core's idle USDC as the backing.
function mvMarkWithNoVenueCVL(uint256 aU, address usdc) returns (uint256, uint256, uint256, uint256) {
    return (0, aU, 0, balanceOfERC20CVL(usdc, _MetaVifi));
}

// No loss, against a claim of at least the float.
function mvNoLossCVL(uint256 aU) returns (uint256, uint256) {
    return (0, aU);
}

// No redemption tokens and no fiat tokens come back, so the position's own book stays as it was.
function mvNoPullCVL() returns (uint256, uint256) {
    return (0, 0);
}
