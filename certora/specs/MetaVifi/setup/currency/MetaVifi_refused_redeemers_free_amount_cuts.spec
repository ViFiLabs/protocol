// The core's code that an exit of a free amount does not reach from its start. Own file: the paths it leaves out.

import "MetaVifi_refused_redeemers_point_definitions.spec";

// The exit and the vault's two float reports stay here, with the views the start itself reads.
// PROVER: each rule of these runs names its calls, so a call cut here is only code the prover no longer reads
methods {
    function _MetaVifi.expansion(bytes32, int256, address, bytes) external returns (uint256, uint256) => NONDET DELETE;

    function _MetaVifi.putFloat(uint256) external => NONDET DELETE;
    function _MetaVifi.drawFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.accrueManagerFee(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.collectManagerFee(address, uint256) external => NONDET DELETE;
    function _MetaVifi.reserveFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.releaseFloat(uint256) external => NONDET DELETE;

    function _MetaVifi.pause(bool, bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.cosignTermination(bytes32) external => NONDET DELETE;
    function _MetaVifi.setVault(address) external => NONDET DELETE;
    function _MetaVifi.setFactory(address) external => NONDET DELETE;
    function _MetaVifi.setKeeper(address) external => NONDET DELETE;

    function _MetaVifi.listAdapter(address, DataTypes.AdmissionParams) external => NONDET DELETE;
    function _MetaVifi.stepAdapterCap(address, uint256, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.delistAdapter(address) external => NONDET DELETE;
    function _MetaVifi.forceDelistAdapter(address) external => NONDET DELETE;
    function _MetaVifi.recoverRetiredVenue(address) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.deployIdle(address, uint256) external => NONDET DELETE;

    function _MetaVifi.pushToHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.pullFromHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.addDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.removeDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.deployHubToHeadroom(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.convertExcessHeadroom(bytes32) external returns (uint256) => NONDET DELETE;

    function _MetaVifi.setOtcPrices(bytes32, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.setOtcFloors(bytes32, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.setThetaMin(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.setAlphaBps(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.syncTheta(bytes32) external => NONDET DELETE;
    function _MetaVifi.registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256) external
        => NONDET DELETE;

    function _MetaVifi.claimFiat(bytes32, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.claimRent(bytes32, address) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.addLiquidity(bytes32, address, uint256, uint256, uint256) external returns (uint256)
        => NONDET DELETE;
    function _MetaVifi.requestRemoveLiquidity(bytes32, address, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.removeLiquidity(bytes32, address, uint256, uint256) external returns (uint256, uint256)
        => NONDET DELETE;
    function _MetaVifi.claimBook(bytes32, address) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.sweepssAMM(bytes32) external returns (uint256, uint256) => NONDET DELETE;
}

// PROVER: the views no rule of these runs reads, cut the same way
methods {
    function _MetaVifi.nav() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.navL() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.navLP(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.residualDepth(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.deployableFloat() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.pendingGain() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.theta(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.terminationPending() external returns (bool) => NONDET DELETE;
    function _MetaVifi.aycStatus() external returns (uint256, address[], uint256) => NONDET DELETE;
    function _MetaVifi.otc(bytes32) external returns (DataTypes.OtcState) => NONDET DELETE;
    function _MetaVifi.otcSnapshot(bytes32) external returns (DataTypes.OtcSnapshot) => NONDET DELETE;
    function _MetaVifi.impairmentResidual() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.liquidCapacity(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.liquidCapacityTotal() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.lambdaOf(bytes32, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.fundedROf(bytes32, uint256, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.splitFeeOf(bytes32, uint256) external returns (uint256, uint256, uint256) => NONDET DELETE;
}

// The core holds 6,100 USDC idle and the exit pays 998, so no venue is asked and no friction is booked. An exit that
// would ask one is left out.
methods {
    function AycLib.fund(DataTypes.AycRegistry storage, mapping(address => uint256) storage, address, uint256)
        external returns (uint256) => mvFreeExitAsksNoVenueCVL();
    function WaterfallLib.absorbFriction(mapping(bytes32 => DataTypes.Currency) storage, bytes32[] storage, uint256)
        external returns (uint256) => mvFreeExitAsksNoVenueCVL();
}

// ==================== Definitions ====================

function mvFreeExitAsksNoVenueCVL() returns uint256 {
    require(false, "SCOPE: an exit paid from the core's idle USDC, with no venue asked");
    return 0;
}

// The amount is free, and its sign picks the path. An exit that names its fiat tokens is left out, not answered.
methods {
    function VARQLib._contractionExactIn(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256,
        bytes calldata) internal returns (uint256) => mvFreeExitNamesItsUsdcCVL();
}

function mvFreeExitNamesItsUsdcCVL() returns uint256 {
    require(false, "SCOPE: an exit that names the USDC it pays out");
    return 0;
}

// PROVER: a desk with no price set fills nothing, as the code answers; its street price record is not written
methods {
    function OtcLib.tryReverseExactOut(mapping(bytes32 => DataTypes.OtcState) storage,
        mapping(bytes32 => uint256) storage, mapping(bytes32 => DataTypes.Currency) storage, address, bytes32, uint256)
        external returns (uint256, uint256) => mvFreeExitDeskAnswersCVL();
}

// The desk's fill: none at a zero price, any value at another one.
function mvFreeExitDeskAnswersCVL() returns (uint256, uint256) {
    if (ghostMvOneOtcPRev128 == 0) {
        return (0, 0);
    }
    uint256 filled;
    uint256 paid;
    return (filled, paid);
}
