// The closing-order start again, with the raise's steps that change nothing there answered without their code.

import "./MetaVifi_raise_slice_closing_order_point_definitions.spec";

methods {
    // UNSAFE: no pool can raise at this start, so the raise places nothing in them and writes no hub down
    function TerminationLib._liquidCapacityTotal(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage,
        address) internal returns (uint256) => mvClosingPointNothingCVL();
    function TerminationLib._pullDepth(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, address,
        uint256 need, uint256) internal returns (uint256) => mvClosingPointAllUnplacedCVL(need);
    function WaterfallLib.absorbStage(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256,
        MetaVifi.VaultStage) external returns (uint256) => mvClosingPointNothingCVL();

    // UNSAFE: the venues are worth what the start's one venue is worth, and the gas floor of their read is not checked
    function AycLib.value(DataTypes.AycRegistry storage, mapping(address => uint256) storage) external
        returns (uint256) => mvClosingPointVenueValueCVL();
    function AycLib.requireResidualGas(DataTypes.AycRegistry storage) external => NONDET;

    // UNSAFE: a raise leaves the venue's watermark where it was; nothing on these paths reads it after a raise
    function AycLib.lowerWatermarksForRaise(DataTypes.AycRegistry storage, mapping(address => uint256) storage,
        uint256) external => NONDET;
}

function mvClosingPointNothingCVL() returns uint256 {
    return 0;
}

// The whole need comes back unplaced.
function mvClosingPointAllUnplacedCVL(uint256 need) returns uint256 {
    return need;
}

// The value of the one listed venue, which answers at a price of the same block and stands under its watermark.
function mvClosingPointVenueValueCVL() returns uint256 {
    env eRead;
    return ghostWfVenueValue[_MetaVifiRaise.adapters(eRead, 0)];
}
