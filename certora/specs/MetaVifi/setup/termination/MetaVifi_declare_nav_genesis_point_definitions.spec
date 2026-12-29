// The keeper's close at the genesis point, for the two nav rules. Own file: the vault's scene runs without these cuts.

import "MetaVifi_nav_genesis_point_pins.spec";
import "MetaVifi_mark_termination_cuts.spec";
import "../core/MetaVifi_real_registration_definitions.spec";

methods {
    // SAFE: markYield, realizeForLoss and enforceTermination leave the scene; its rules call declareTermination alone
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256)
        => NONDET DELETE;

    // PROVER: the other calls neither rule makes, cut so the prover no longer reads them
    function _MetaVifi.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifi.recoverRetiredVenue(address) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.addLiquidity(bytes32, address, uint256, uint256, uint256) external returns (uint256)
        => NONDET DELETE;
    function _MetaVifi.setOtcPrices(bytes32, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.setThetaMin(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.setAlphaBps(bytes32, uint256) external => NONDET DELETE;

    // PROVER: the views neither rule reads, cut the same way; nav stays, both rules read it
    function _MetaVifi.navL() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.navLP(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.residualDepth(bytes32) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.maxDraw() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.vaultLiquidity() external returns (uint256, uint256, bool) => NONDET DELETE;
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

// The keeper's declare call on the one registered currency at that point, one second after governance's co-sign.
function setupDeclareNavAtGenesis(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the call terminates the registered currency");
    require(e.msg.sender == ghostMvKeeper, "SCOPE: the keeper calls, as the door's keeper check admits");
    mvPinNavGenesisPoint(e);
    require(e.block.timestamp == 1794873601 && ghostMvOneCosignedAtOf256 == 1794873600,
        "SCOPE: governance co-signed the termination one second before the call");
    // what the shared genesis pins leave free
    mvRealVpammAtGenesis();
    mvRealNothingOpenWithV4();
    mvRealStablePoolSettings();
    mvRealStablePoolSeed();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealNoRent();
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
}
