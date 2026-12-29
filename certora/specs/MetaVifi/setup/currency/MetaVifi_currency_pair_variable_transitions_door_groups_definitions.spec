import "../../MetaVifi_currency_pair/MetaVifi_currency_pair_variable_transitions.spec";

// The airlock and depth functions of ID_DOOR_MV; with the next two groups they partition its eighteen functions.
definition ID_DOOR_AIRLOCK_MV(method f) returns bool =
    f.selector == sig:pushToHub(bytes32, uint256).selector
    || f.selector == sig:pullFromHub(bytes32, uint256).selector
    || f.selector == sig:addDepth(bytes32, uint256).selector
    || f.selector == sig:removeDepth(bytes32, uint256).selector
    || f.selector == sig:deployHubToHeadroom(bytes32, uint256).selector
    || f.selector == sig:convertExcessHeadroom(bytes32).selector;

// The claim and Guarantor functions of ID_DOOR_MV.
definition ID_DOOR_GUARANTOR_MV(method f) returns bool =
    f.selector == sig:claimFiat(bytes32, uint256).selector
    || f.selector == sig:claimRent(bytes32, address).selector
    || f.selector == sig:addLiquidity(bytes32, address, uint256, uint256, uint256).selector
    || f.selector == sig:requestRemoveLiquidity(bytes32, address, uint256).selector
    || f.selector == sig:removeLiquidity(bytes32, address, uint256, uint256).selector
    || f.selector == sig:claimBook(bytes32, address).selector
    || f.selector == sig:sweepssAMM(bytes32).selector;

// The governance and clock functions of ID_DOOR_MV.
definition ID_DOOR_GOVERNANCE_MV(method f) returns bool =
    f.selector == sig:cosignTermination(bytes32).selector
    || f.selector == sig:pause(bool, bytes32, uint256).selector
    || f.selector == sig:setAlphaBps(bytes32, uint256).selector
    || f.selector == sig:setOtcFloors(bytes32, uint256, uint256).selector
    || f.selector == sig:syncTheta(bytes32).selector;
