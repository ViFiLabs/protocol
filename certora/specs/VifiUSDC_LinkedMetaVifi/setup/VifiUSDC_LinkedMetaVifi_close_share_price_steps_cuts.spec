// The calls neither the pricing nor the close makes, as methods entries; the two halves of that example import it.

import "VifiUSDC_LinkedMetaVifi_close_share_price_point_definitions.spec";

// Each half cuts the calls of the other one itself.
// PROVER: each rule of these runs names its calls, so a call cut here is only code the prover no longer reads
methods {
    function _MetaVifi.putFloat(uint256) external => NONDET DELETE;
    function _MetaVifi.drawFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.collectManagerFee(address, uint256) external => NONDET DELETE;
    function _MetaVifi.releaseFloat(uint256) external => NONDET DELETE;

    function _MetaVifi.pause(bool, bytes32, uint256) external => NONDET DELETE;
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

// PROVER: the core's views neither half reads, cut the same way; nav and theta stay
methods {
    function _MetaVifi.navL() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.navLP(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.residualDepth(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.maxDraw() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.vaultLiquidity() external returns (uint256, uint256, bool) => NONDET DELETE;
    function _MetaVifi.deployableFloat() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.pendingGain() external returns (uint256) => NONDET DELETE;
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

// PROVER: the vault's other calls, cut the same way; sharePrice and the pricing stay
methods {
    function VifiUSDCHarness.setEpochTiming(uint64, uint64) external => NONDET DELETE;
    function VifiUSDCHarness.setFees(uint16, uint16, uint16, uint16) external => NONDET DELETE;
    function VifiUSDCHarness.setOperator(address, bool) external returns (bool) => NONDET DELETE;
    function VifiUSDCHarness.rollOpenEpoch() external returns (uint64) => NONDET DELETE;
    function VifiUSDCHarness.deposit(uint256, address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.mint(uint256, address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.requestRedeem(uint256, address, address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.fund() external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.clearDust(address) external => NONDET DELETE;
    function VifiUSDCHarness.redeem(uint256, address, address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.withdraw(uint256, address, address) external returns (uint256) => NONDET DELETE;

    function VifiUSDCHarness.previewDeposit(uint256) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.previewMint(uint256) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.maxDeposit(address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.maxMint(address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.maxRedeem(address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.maxWithdraw(address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.pendingRedeemRequest(uint256, address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.claimableRedeemRequest(uint256, address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.claimableExt(uint64, address) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.settlementAssetsExt(uint64, uint256) external returns (uint256) => NONDET DELETE;
    function VifiUSDCHarness.peekHeadExt(address) external returns (uint64, bool) => NONDET DELETE;
}
