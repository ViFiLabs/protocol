// The alias, methods entries and premises of the MetaVifi exit-out slice specs, which import this file.

using VARQLibExitOutHarness as _VarqExit;

methods {
    function _VarqExit.poolManagerAddress() external returns (address) envfree;
    function _VarqExit.vpammLeg0Of(bytes32) external returns (address) envfree;
    function _VarqExit.vpammLeg1Of(bytes32) external returns (address) envfree;
    function _VarqExit.ftOf(bytes32) external returns (address) envfree;
    function _VarqExit.rtOf(bytes32) external returns (address) envfree;
    function _VarqExit.ftIsCurrency0Of(bytes32) external returns (bool) envfree;
    function _VarqExit.sUOf(bytes32) external returns (uint256) envfree;
    function _VarqExit.qUOf(bytes32) external returns (uint256) envfree;
    function _VarqExit.bUOf(bytes32) external returns (uint256) envfree;
    function _VarqExit.zFOf(bytes32) external returns (uint256) envfree;
    function _VarqExit.gammaOf(bytes32) external returns (uint256) envfree;
    function _VarqExit.pRevOf(bytes32) external returns (uint256) envfree;

    // SAFE: the ssAMM hook's share count for the fee split, answered free
    function _.totalShares() external => NONDET UNRESOLVED;
}

// The registration's vpAMM key check (AirlockLib._checkKeys): the key pairs FT and RT sorted, the fiat-first flag with
// it, since VARQLib pays and takes by the tokens while the PoolManager model books the swap on the key's currencies.
function requireVarqExitKeyMatchesTokens(bytes32 id) {
    address ft = _VarqExit.ftOf(id);
    address rt = _VarqExit.rtOf(id);
    address lo = ft < rt ? ft : rt;
    address hi = ft < rt ? rt : ft;
    require(_VarqExit.vpammLeg0Of(id) == lo && _VarqExit.vpammLeg1Of(id) == hi
        && _VarqExit.ftIsCurrency0Of(id) == (lo == ft),
        "TRUSTED: registration checks the pool key against the tokens");
}

// The core's PoolManager is a contract of its own, as the core's scenes bind it: at the harness's own address a
// payment would be a transfer to itself, which the model's settle reads as nothing paid.
function requireVarqExitPoolManagerApart() {
    address pm = _VarqExit.poolManagerAddress();
    setupPoolManager(pm);
    require(pm != _VarqExit, "SCOPE: the PoolManager is a contract apart from the core");
}

// Both legs of the currency stand over this core, which alone mints and burns them, as the factory deploys them.
function requireVarqExitLegsOverThisCore(bytes32 id) {
    setupSplitLeg(_VarqExit.ftOf(id), _VarqExit);
    setupSplitLeg(_VarqExit.rtOf(id), _VarqExit);
}
