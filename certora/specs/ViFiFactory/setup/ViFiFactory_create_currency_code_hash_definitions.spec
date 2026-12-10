// The code-hash scene's start: the NGN point's setup, copied, with a wider dispatch list onto stubs that answer, the
// scene's addresses apart and fresh new tokens. Keep the copied lines in step with the NGN point's setup.

import "../../shared/env.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
// On the fix branch the confs link the factory's gate to the scene's OracleGate, whose isBound reads its OracleZk:
// the OracleZk model of the gate's own scene answers that read.
import "../../oracle/OracleZk/setup/OracleZk_cvl.spec";

using OracleGate as _NgnGate;
using MetaVifiRegistrationStandIn as _NgnCore;
using ViFiFactoryHookReadStub as _VfHookReadStub;

methods {
    // SAFE: the ssAMM hook's lock, an immutable getter that never reverts; one ghost answers it
    function _.commitmentLock() external => ghostVfNgnCommitmentLock expect uint256 ALL;
    // SAFE: the ssAMM hook's amplification, an immutable getter that never reverts; one ghost per hook answers it
    function _.amplification() external => ghostVfNgnAmplification[calledContract] expect uint256 ALL;
    // SAFE: the hook's scale of a leg, which the door reads once, for the fiat leg; one ghost per hook answers it
    function _.wadScale(address) external => ghostVfNgnWadScale[calledContract] expect uint256 ALL;
    // SAFE: the core's keeper, a getter of stored state that never reverts; one ghost answers it
    function _.keeper() external => ghostVfNgnKeeper expect address ALL;
    // SAFE: the VARQ hook's core, an immutable getter that never reverts; one ghost per hook answers it
    function _.metaVifi() external => ghostVfNgnHookCore[calledContract] expect address ALL;
    // SAFE: the USDC a hook or the core names, a getter that never reverts; one ghost per contract answers it
    function _.usdc() external => ghostVfNgnUsdc[calledContract] expect address ALL;
    function oracleGate() external returns (address) envfree;
    function vpammHook() external returns (address) envfree;
    function ViFiFactoryHookReadStub.amplificationAnswer() external returns (uint256) envfree;
    function ViFiFactoryHookReadStub.wadScaleAnswer() external returns (uint256) envfree;
    // SAFE: a call with no resolved signature lands on its entry by selector; the rest answer free, no writes
    unresolved external in ViFiFactoryHarness.createCurrency(ViFiFactory.CurrencyParams) => DISPATCH [
        OracleGate.rate(bytes32),
        ViFiFactoryHookReadStub.amplification(),
        ViFiFactoryHookReadStub.wadScale(address),
        ViFiFactoryCoreCallStub.registerCurrency(bytes32,DataTypes.Currency,GenesisMath.Genesis,uint256)
    ] default NONDET;
    // SAFE: the registration the list lands on the stub writes nothing, as the stand-in's; the model adds a require
    function ViFiFactoryCoreCallStub._registration(address ft, address rt, address ss, address varq, address vp,
        address fiat, address issuer) internal => registerTheNgnTokensCVL(ft, rt, ss, varq, vp, fiat, issuer);
}

// The hooks' and the core's answers the door reads, fixed within a rule.
persistent ghost uint256 ghostVfNgnCommitmentLock;
persistent ghost mapping(address => uint256) ghostVfNgnAmplification;
persistent ghost mapping(address => uint256) ghostVfNgnWadScale;
persistent ghost address ghostVfNgnKeeper;
persistent ghost mapping(address => address) ghostVfNgnHookCore;
persistent ghost mapping(address => address) ghostVfNgnUsdc;

// The NGN deployment's admission as its config writes it, sent by the core's keeper to a factory built with the
// chain's gate: genesis, fees, floor, amplification, spacing, the cNGN scale; rate source, its rate, hooks free.
function requireTheNgnAdmission(env e, ViFiFactory.CurrencyParams p) {
    setupEnv(e);
    require(oracleGate() == _NgnGate, "TRUSTED: Deploy.genesis builds the factory with the gate");
    require(e.msg.sender == ghostVfNgnKeeper, "SCOPE: the core's bound keeper sends it, as the door demands");
    require(p.currencyName.length == 3, "SCOPE: a three-letter name, as the config's NGN");
    require(p.provision == 100000000000 && p.premium == 66450000000000000000 && p.buffer == 500000000000000000,
        "SCOPE: the config's genesis: a provision of 100,000 USDC, a premium of 66.45, half of it the buffer");
    require(p.gamma == 0 && p.alphaBps == 10000 && p.ssammFee == 0 && p.vpammFee == 0,
        "SCOPE: no fee, the split at its ceiling and no pool fee, as the config sets");
    require(p.thetaMin == 100000000000000000 && p.ssammA == 1000 && p.vpammTickSpacing == 60,
        "SCOPE: the config's exit-depth floor, amplification and vpAMM spacing");
    require(ghostVfNgnWadScale[p.ssammHook] == 1000000000000, "SCOPE: a six-decimal rwaFiat, as the config's cNGN");
    requireTheCodeHashSceneStart(p);
}

// The scene's start after the admission: the deployment's contracts each at its own address, and the read stub
// answering as the ssAMM hook, the one hook whose two reads the dispatch list lands on it.
function requireTheCodeHashSceneStart(ViFiFactory.CurrencyParams p) {
    address ss = p.ssammHook;
    address varq = p.varqHook;
    address vp = vpammHook();
    address usdc = ghostVfNgnUsdc[_NgnCore];
    address fiat = p.rwaFiat;
    require(varq != ss && varq != vp && varq != _NgnCore && varq != currentContract && varq != _NgnGate
        && varq != usdc && varq != fiat && ss != vp && ss != _NgnCore && ss != currentContract && ss != _NgnGate
        && ss != usdc && ss != fiat && vp != _NgnCore && vp != currentContract && vp != _NgnGate && vp != usdc
        && vp != fiat && _NgnCore != currentContract && _NgnCore != _NgnGate && _NgnCore != usdc && _NgnCore != fiat
        && currentContract != _NgnGate && currentContract != usdc && currentContract != fiat && _NgnGate != usdc
        && _NgnGate != fiat && usdc != fiat,
        "SCOPE: hooks, core, factory, gate, USDC, rwaFiat apart");
    require(_VfHookReadStub.amplificationAnswer() == ghostVfNgnAmplification[ss]
        && _VfHookReadStub.wadScaleAnswer() == ghostVfNgnWadScale[ss],
        "SAFE: the read stub answers as the ssAMM hook");
}

// An address the scene names: the core, the factory, the gate, the core's USDC, the keeper, the registration's rwaFiat,
// Issuer and three hooks, or a precompile.
definition vfNgnNamedAddress(address a, address ss, address varq, address vp, address fiat, address issuer)
    returns bool =
    a == _NgnCore || a == currentContract || a == _NgnGate || a == ghostVfNgnUsdc[_NgnCore] || a == ghostVfNgnKeeper
    || a == fiat || a == issuer || a == ss || a == varq || a == vp || to_mathint(a) <= 255;

// A completed creation's registration, where the stub hands its addresses over: the two new tokens at fresh
// addresses, as CREATE deploys them.
function registerTheNgnTokensCVL(address ft, address rt, address ss, address varq, address vp, address fiat,
    address issuer) {
    require(ft != rt && !vfNgnNamedAddress(ft, ss, varq, vp, fiat, issuer)
        && !vfNgnNamedAddress(rt, ss, varq, vp, fiat, issuer),
        "SAFE: CREATE puts each new token at a fresh address");
}

// The addresses whose code hash a call reads, marked by the opcode hook below; the rule clears the mark first.
persistent ghost mapping(address => bool) ghostVfCodeHashRead;

// SAFE: marks the address an EXTCODEHASH reads and leaves the hash the Prover gives free
hook EXTCODEHASH(address a) bytes32 h {
    ghostVfCodeHashRead[a] = true;
}
