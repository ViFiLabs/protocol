// The alias, methods entries and PoolManager premise of the MetaVifi delta slice spec, which imports this file.

using AirlockLibDeltaHarness as _AirlockDelta;

methods {
    function _AirlockDelta.poolManagerAddress() external returns (address) envfree;
    function _AirlockDelta.vpammLeg0Of(bytes32) external returns (address) envfree;
    function _AirlockDelta.vpammLeg1Of(bytes32) external returns (address) envfree;
}

// The core's PoolManager is a contract of its own, as the core's scenes bind it: at the harness's own address a
// payment would be a transfer to itself, which the model's settle reads as nothing paid.
function requireAirlockDeltaPoolManagerApart() {
    address pm = _AirlockDelta.poolManagerAddress();
    setupPoolManager(pm);
    require(pm != _AirlockDelta, "SAFE: the PoolManager is a contract of its own, apart from the core");
}
