// The core's code that the expansion example never runs, cut. Own file: only its light run.

import "MetaVifi_LinkedssAMMHook_contraction_example_definitions.spec";

methods {
    // UNSAFE: the desk's _quote, _unpack and _pack are replaced on reading the code, not run
    function OtcLib._quote(DataTypes.Currency storage, bytes32, uint256 price, bool, OtcLib.Observation memory) internal
        returns (uint256) => msLightDeskQuoteCVL(price);

    // SAFE: only a desk fill reads the standing, and the desk fills nothing at a zero price
    function OtcLib._standing(address, mapping(bytes32 => DataTypes.Currency) storage, bytes32) internal
        returns (OtcLib.Standing memory) => msLightNoStandingCVL();

    // SAFE: both calls name the amount paid in, so nothing sized from an exact output runs
    function OtcLib.tryForwardExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => msLightNoPairCVL();
    function OtcLib.tryReverseExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => msLightNoPairCVL();
    function VARQLib._usdcInForFtOut(address, DataTypes.Currency storage, bytes32, uint256) internal
        returns (uint256) => msLightNotRunCVL();
    function VARQLib._vpammExitExactOut(address, mapping(bytes32 => uint256) storage, DataTypes.Currency storage,
        bytes32, uint256, uint256, bytes calldata) internal returns (uint256) => msLightNotRunCVL();

    // SAFE: the sale keeps enough fiat tokens for the whole exercise, so it is never cut down
    function VARQLib.exercisable(uint256, uint256, uint256, uint256) internal returns (uint256) => msLightNotRunCVL();

    // SAFE: the core holds enough USDC to pay the sale, so it asks no venue
    function AycLib.fund(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address, uint256)
        external returns (uint256) => msLightNotRunCVL();

    // SAFE: no breach of the theta floor is recorded and none starts, so the clock counts no time
    function ThetaClockLib.breachTime(DataTypes.ThetaClock memory, uint256, uint256, uint256) internal
        returns (uint256) => msLightNotRunCVL();

    // UNSAFE: the desk's _quote, _unpack and _pack are replaced on reading the code, not run
    function OtcLib._unpack(uint256 word) internal returns (DataTypes.OtcSnapshot memory)
        => msLightEmptyRecordCVL(word);

    // UNSAFE: the desk's _quote, _unpack and _pack are replaced on reading the code, not run
    function OtcLib._pack(DataTypes.OtcSnapshot memory) internal returns (uint256) => NONDET;
}

// Code the examples never run: a run that reaches it ends here, so it can drop an example and never invent one.
function msLightNotRunCVL() returns uint256 {
    require(false, "SAFE: a run that reaches code the example never runs is no example");
    return 0;
}

function msLightNoPairCVL() returns (uint256, uint256) {
    require(false, "SAFE: a run that sizes an exact output is no example of an exact input");
    return (0, 0);
}

function msLightNoStandingCVL() returns OtcLib.Standing {
    OtcLib.Standing s;
    require(false, "SAFE: a run in which the desk fills is no example of a desk with no price");
    return s;
}

function msLightDeskQuoteCVL(uint256 price) returns uint256 {
    require(price == 0, "SAFE: a run with a desk price set is no example of a desk with no price");
    return 0;
}

function msLightEmptyRecordCVL(uint256 word) returns DataTypes.OtcSnapshot {
    DataTypes.OtcSnapshot w;
    require(word == 0, "SCOPE: the desk's record still empty, as the registration leaves it");
    require(w.sBlock == 0 && w.mark == 0 && w.blockLow == 0 && w.markTime == 0,
        "SAFE: the four fields of a zero word");
    return w;
}
