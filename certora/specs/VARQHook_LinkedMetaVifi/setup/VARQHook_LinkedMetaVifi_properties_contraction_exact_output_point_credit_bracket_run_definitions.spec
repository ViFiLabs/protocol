methods {
    // SAFE: idle USDC pinned at 1.4e21 tops every payout here (1e6, or 1.395e21) and the copy moves only FT
    function AycLib.fund(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address, uint256)
        external returns (uint256) => qmPointFundNoPullCVL();
}

// The venue funding's answer at the point: nothing pulled, no friction.
function qmPointFundNoPullCVL() returns uint256 {
    return 0;
}
