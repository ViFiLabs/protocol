// The alias, methods entries and two premises of the MetaVifi VARQ delta slice spec, which imports this file.

using VARQLibDeltaHarness as _VarqDelta;

methods {
    function _VarqDelta.poolManagerAddress() external returns (address) envfree;
    function _VarqDelta.vpammLeg0Of(bytes32) external returns (address) envfree;
    function _VarqDelta.vpammLeg1Of(bytes32) external returns (address) envfree;
    function _VarqDelta.ftOf(bytes32) external returns (address) envfree;
    function _VarqDelta.rtOf(bytes32) external returns (address) envfree;
    function _VarqDelta.ftIsCurrency0Of(bytes32) external returns (bool) envfree;
}

// The registration's vpAMM key check (AirlockLib._checkKeys): the key pairs FT and RT sorted, the fiat-first flag with
// it, since VARQLib pays and takes by the tokens while the PoolManager model books the swap on the key's currencies.
function requireVarqDeltaKeyMatchesTokens(bytes32 id) {
    address ft = _VarqDelta.ftOf(id);
    address rt = _VarqDelta.rtOf(id);
    address lo = ft < rt ? ft : rt;
    address hi = ft < rt ? rt : ft;
    require(_VarqDelta.vpammLeg0Of(id) == lo && _VarqDelta.vpammLeg1Of(id) == hi
        && _VarqDelta.ftIsCurrency0Of(id) == (lo == ft),
        "TRUSTED: registration checks the pool key against the tokens");
}

// The core's PoolManager is a contract of its own, as the core's scenes bind it: at the harness's own address a
// payment would be a transfer to itself, which the model's settle reads as nothing paid.
function requireVarqDeltaPoolManagerApart() {
    address pm = _VarqDelta.poolManagerAddress();
    setupPoolManager(pm);
    require(pm != _VarqDelta, "SAFE: the PoolManager is a contract of its own, apart from the core");
}
