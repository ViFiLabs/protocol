// The core's calls that no rule on one single call makes, as methods entries; two specs' scenes import this file.

// The importing scene keeps the one call its rules make, and cuts listAdapter or claimFiat itself.
// PROVER: each rule of these scenes names its call, so a call cut here is only code the prover no longer reads
methods {
    function MetaVifiHarness.expansion(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;
    function MetaVifiHarness.contraction(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;

    function MetaVifiHarness.putFloat(uint256) external => NONDET DELETE;
    function MetaVifiHarness.drawFloat(uint256) external returns (uint256) => NONDET DELETE;
    function MetaVifiHarness.accrueManagerFee(uint256) external returns (uint256) => NONDET DELETE;
    function MetaVifiHarness.collectManagerFee(address, uint256) external => NONDET DELETE;
    function MetaVifiHarness.reserveFloat(uint256) external returns (uint256) => NONDET DELETE;
    function MetaVifiHarness.releaseFloat(uint256) external => NONDET DELETE;

    function MetaVifiHarness.pause(bool, bytes32, uint256) external => NONDET DELETE;
    function MetaVifiHarness.cosignTermination(bytes32) external => NONDET DELETE;
    function MetaVifiHarness.setVault(address) external => NONDET DELETE;
    function MetaVifiHarness.setFactory(address) external => NONDET DELETE;
    function MetaVifiHarness.setKeeper(address) external => NONDET DELETE;

    function MetaVifiHarness.stepAdapterCap(address, uint256, uint256, uint256) external => NONDET DELETE;
    function MetaVifiHarness.delistAdapter(address) external => NONDET DELETE;
    function MetaVifiHarness.forceDelistAdapter(address) external => NONDET DELETE;
    function MetaVifiHarness.recoverRetiredVenue(address) external returns (uint256) => NONDET DELETE;
    function MetaVifiHarness.deployIdle(address, uint256) external => NONDET DELETE;

    function MetaVifiHarness.pushToHub(bytes32, uint256) external => NONDET DELETE;
    function MetaVifiHarness.pullFromHub(bytes32, uint256) external => NONDET DELETE;
    function MetaVifiHarness.addDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function MetaVifiHarness.removeDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function MetaVifiHarness.deployHubToHeadroom(bytes32, uint256) external => NONDET DELETE;
    function MetaVifiHarness.convertExcessHeadroom(bytes32) external returns (uint256) => NONDET DELETE;

    function MetaVifiHarness.setOtcPrices(bytes32, uint256, uint256) external => NONDET DELETE;
    function MetaVifiHarness.setOtcFloors(bytes32, uint256, uint256) external => NONDET DELETE;
    function MetaVifiHarness.setThetaMin(bytes32, uint256) external => NONDET DELETE;
    function MetaVifiHarness.setAlphaBps(bytes32, uint256) external => NONDET DELETE;
    function MetaVifiHarness.syncTheta(bytes32) external => NONDET DELETE;

    function MetaVifiHarness.registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256) external
        => NONDET DELETE;

    function MetaVifiHarness.claimRent(bytes32, address) external returns (uint256) => NONDET DELETE;
    function MetaVifiHarness.addLiquidity(bytes32, address, uint256, uint256, uint256) external returns (uint256)
        => NONDET DELETE;
    function MetaVifiHarness.requestRemoveLiquidity(bytes32, address, uint256) external returns (uint256)
        => NONDET DELETE;
    function MetaVifiHarness.removeLiquidity(bytes32, address, uint256, uint256) external returns (uint256, uint256)
        => NONDET DELETE;
    function MetaVifiHarness.claimBook(bytes32, address) external returns (uint256, uint256) => NONDET DELETE;
    function MetaVifiHarness.sweepssAMM(bytes32) external returns (uint256, uint256) => NONDET DELETE;
}
