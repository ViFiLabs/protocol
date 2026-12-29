// What the round trip's light run answers in place of code: the desk that is off, the fee split and the curve's reads.

import "../../../shared/tokens/safe_erc20.spec";

methods {
    // SAFE: a zero door price returns no fill and no payout, the code's own early return
    // SAFE: the entry's observer write, read by the desk alone, and its reverts are dropped
    function OtcLib.tryForward(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => mvTripDeskOffCVL();
    function OtcLib.tryForwardExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => mvTripDeskOffCVL();
    function OtcLib.tryReverse(mapping(bytes32 => DataTypes.OtcState) storage, mapping(bytes32 => uint256) storage,
        mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256) external returns (uint256, uint256)
        => mvTripDeskOffCVL();
    function OtcLib.tryReverseExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => mvTripDeskOffCVL();

    // SAFE: any split of a fee, the code's among them; it feeds the two fee books, which no trade reads back
    function CoreLib.splitFee(DataTypes.Currency storage, uint256) internal returns (uint256, uint256, uint256)
        => NONDET;

    // SAFE: the rent index is written for the Guarantors, and no trade reads it
    function CoreLib.accrueRent(mapping(bytes32 => uint256) storage, bytes32, uint256, uint256) internal => NONDET;

    // SAFE: the curve's two reserves answered by any pair, the code's among them; they feed the free exit size alone
    function CoreLib.curveReserves(address, DataTypes.Currency storage) internal returns (uint256, uint256) => NONDET;

    // SAFE: any size, the code's among them; only an exact output purchase asks for it
    function VARQLib._usdcInForFtOut(address, DataTypes.Currency storage, bytes32, uint256) internal returns (uint256)
        => NONDET;

    // SAFE: only an exact output sale runs it, which the answer checks
    function VARQLib._vpammExitExactOut(address, mapping(bytes32 => uint256) storage, DataTypes.Currency storage,
        bytes32, uint256, uint256, bytes calldata) internal returns (uint256) => mvTripNoExactOutSaleCVL();
}

// The desk's answer at a zero door price: nothing filled, nothing paid.
function mvTripDeskOffCVL() returns (uint256, uint256) {
    return (0, 0);
}

// The trip sells an exact input, so a call of the exact output exit fails the run.
function mvTripNoExactOutSaleCVL() returns uint256 {
    assert(false, "the trip never sells for an exact output");
    return 0;
}
