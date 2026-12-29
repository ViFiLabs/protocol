// The core's calls that no rule of the closing-order runs makes, as methods entries; those runs import this file.

import "./MetaVifi_raise_slice_close_writes_definitions.spec";

// claimFiat stays here: one path of these runs claims. A run whose rules never claim cuts it itself.
// PROVER: each rule of these runs names its calls, so a call cut here is only code the prover no longer reads
methods {
    function _MetaVifiRaise.expansion(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;
    function _MetaVifiRaise.contraction(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;

    function _MetaVifiRaise.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifiRaise.declareTermination(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256)
        => NONDET DELETE;

    function _MetaVifiRaise.putFloat(uint256) external => NONDET DELETE;
    function _MetaVifiRaise.drawFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.accrueManagerFee(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.collectManagerFee(address, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.reserveFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.releaseFloat(uint256) external => NONDET DELETE;

    function _MetaVifiRaise.pause(bool, bytes32, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.cosignTermination(bytes32) external => NONDET DELETE;
    function _MetaVifiRaise.setVault(address) external => NONDET DELETE;
    function _MetaVifiRaise.setFactory(address) external => NONDET DELETE;
    function _MetaVifiRaise.setKeeper(address) external => NONDET DELETE;

    function _MetaVifiRaise.listAdapter(address, DataTypes.AdmissionParams) external => NONDET DELETE;
    function _MetaVifiRaise.stepAdapterCap(address, uint256, uint256, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifiRaise.delistAdapter(address) external => NONDET DELETE;
    function _MetaVifiRaise.forceDelistAdapter(address) external => NONDET DELETE;
    function _MetaVifiRaise.recoverRetiredVenue(address) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.deployIdle(address, uint256) external => NONDET DELETE;

    function _MetaVifiRaise.pushToHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.pullFromHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.addDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifiRaise.removeDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifiRaise.deployHubToHeadroom(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.convertExcessHeadroom(bytes32) external returns (uint256) => NONDET DELETE;

    function _MetaVifiRaise.setOtcPrices(bytes32, uint256, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.setOtcFloors(bytes32, uint256, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.setThetaMin(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.setAlphaBps(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifiRaise.syncTheta(bytes32) external => NONDET DELETE;

    function _MetaVifiRaise.registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256) external
        => NONDET DELETE;

    function _MetaVifiRaise.claimRent(bytes32, address) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.addLiquidity(bytes32, address, uint256, uint256, uint256) external returns (uint256)
        => NONDET DELETE;
    function _MetaVifiRaise.requestRemoveLiquidity(bytes32, address, uint256) external returns (uint256)
        => NONDET DELETE;
    function _MetaVifiRaise.removeLiquidity(bytes32, address, uint256, uint256) external returns (uint256, uint256)
        => NONDET DELETE;
    function _MetaVifiRaise.claimBook(bytes32, address) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifiRaise.sweepssAMM(bytes32) external returns (uint256, uint256) => NONDET DELETE;
}

// PROVER: the views no rule of these runs reads, cut the same way
methods {
    function _MetaVifiRaise.nav() external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.navL() external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.navLP(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.residualDepth(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.maxDraw() external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.vaultLiquidity() external returns (uint256, uint256, bool) => NONDET DELETE;
    function _MetaVifiRaise.deployableFloat() external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.theta(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.terminationPending() external returns (bool) => NONDET DELETE;
    function _MetaVifiRaise.aycStatus() external returns (uint256, address[], uint256) => NONDET DELETE;
    function _MetaVifiRaise.otc(bytes32) external returns (DataTypes.OtcState) => NONDET DELETE;
    function _MetaVifiRaise.otcSnapshot(bytes32) external returns (DataTypes.OtcSnapshot) => NONDET DELETE;
    function _MetaVifiRaise.lambdaOf(bytes32, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.fundedROf(bytes32, uint256, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifiRaise.splitFeeOf(bytes32, uint256) external returns (uint256, uint256, uint256)
        => NONDET DELETE;
    function _MetaVifiRaise.poolRedemptionOf(bytes32) external returns (uint256) => NONDET DELETE;
}
