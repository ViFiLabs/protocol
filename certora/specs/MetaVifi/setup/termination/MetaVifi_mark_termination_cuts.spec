// The mark_termination scene's door cuts, as methods entries; that scene's runners and category specs import this file.

// UNSAFE: the mark lane's configurations exclude addLiquidity, which the baseline keeps; no mark rule checks it
methods {
    // UNSAFE: expansion and contraction leave this scene, as they leave the valid-state baseline; no mark door swaps.
    function _MetaVifi.expansion(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;
    function _MetaVifi.contraction(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;

    // UNSAFE: putFloat, drawFloat, accrueManagerFee, reserveFloat, releaseFloat leave; float and reservation as found
    function _MetaVifi.putFloat(uint256) external => NONDET DELETE;
    function _MetaVifi.drawFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.accrueManagerFee(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.reserveFloat(uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.releaseFloat(uint256) external => NONDET DELETE;

    // UNSAFE: pause, cosignTermination, setVault, setFactory and setKeeper leave this scene (a cosign is a pre state)
    function _MetaVifi.pause(bool, bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.cosignTermination(bytes32) external => NONDET DELETE;
    function _MetaVifi.setVault(address) external => NONDET DELETE;
    function _MetaVifi.setFactory(address) external => NONDET DELETE;
    function _MetaVifi.setKeeper(address) external => NONDET DELETE;

    // UNSAFE: listAdapter, stepAdapterCap, delistAdapter, deployIdle, collectManagerFee leave; venues as found, two max
    function _MetaVifi.listAdapter(address, DataTypes.AdmissionParams) external => NONDET DELETE;
    function _MetaVifi.stepAdapterCap(address, uint256, uint256, uint256) external => NONDET DELETE;
    function _MetaVifi.delistAdapter(address) external => NONDET DELETE;
    function _MetaVifi.deployIdle(address, uint256) external => NONDET DELETE;
    function _MetaVifi.collectManagerFee(address, uint256) external => NONDET DELETE;

    // UNSAFE: pushToHub, pullFromHub, addDepth, removeDepth, deployHubToHeadroom, convertExcessHeadroom leave
    function _MetaVifi.pushToHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.pullFromHub(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.addDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    // The raise still pulls depth through the library's removeDepth.
    function _MetaVifi.removeDepth(bytes32, uint256) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.deployHubToHeadroom(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.convertExcessHeadroom(bytes32) external returns (uint256) => NONDET DELETE;

    // UNSAFE: setOtcPremiumLimit and setOtcFloors leave this scene; the baseline keeps them.
    function _MetaVifi.setOtcPremiumLimit(bytes32, uint256) external => NONDET DELETE;
    function _MetaVifi.setOtcFloors(bytes32, uint256, uint256) external => NONDET DELETE;

    // UNSAFE: registerCurrency leaves this scene; the registry is a pre state of at most two currencies
    function _MetaVifi.registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256) external
        => NONDET DELETE;

    // UNSAFE: claimFiat and claimRent leave this scene; a termination here opens claims that only the baseline pays
    function _MetaVifi.claimFiat(bytes32, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.claimRent(bytes32, address) external returns (uint256) => NONDET DELETE;

    // UNSAFE: requestRemoveLiquidity, removeLiquidity, claimBook and sweepssAMM leave this scene
    function _MetaVifi.requestRemoveLiquidity(bytes32, address, uint256) external returns (uint256) => NONDET DELETE;
    function _MetaVifi.removeLiquidity(bytes32, address, uint256, uint256) external returns (uint256, uint256)
        => NONDET DELETE;
    function _MetaVifi.claimBook(bytes32, address) external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.sweepssAMM(bytes32) external returns (uint256, uint256) => NONDET DELETE;

    // UNSAFE: syncTheta leaves this scene; the theta sync behind it still runs inside enforceTermination
    function _MetaVifi.syncTheta(bytes32) external => NONDET DELETE;
}
