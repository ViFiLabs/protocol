// The NGN point scene, copied from its setup, with the door's staleness and binding reads landing on the gate's
// own code: the copy's list leaves both to its default, a free answer the gate's state never constrains.

import "../../shared/env.spec";
import "../../oracle/OracleGate/setup/OracleGate_cvl.spec";
// On the fix branch the confs link the factory's gate to the scene's OracleGate, whose isBound reads its OracleZk:
// the OracleZk model of the gate's own scene answers that read.
import "../../oracle/OracleZk/setup/OracleZk_cvl.spec";

using OracleGate as _NgnGate;

methods {
    // SAFE: the ssAMM hook's lock, a getter of the proxy's storage that never reverts; one ghost answers it
    function _.commitmentLock() external => ghostVfNgnCommitmentLock expect uint64 ALL;
    // SAFE: the ssAMM hook's amplification, a getter of the proxy's storage that never reverts; one ghost per hook
    function _.amplification() external => ghostVfNgnAmplification[calledContract] expect uint64 ALL;
    // SAFE: the hook's scale of a leg, which the door reads once, for the fiat leg; one ghost per hook answers it
    function _.wadScale(address) external => ghostVfNgnWadScale[calledContract] expect uint256 ALL;
    // SAFE: the core's keeper, a getter of stored state that never reverts; one ghost answers it
    function _.keeper() external => ghostVfNgnKeeper expect address ALL;
    // SAFE: the VARQ hook's core, an immutable getter that never reverts; one ghost per hook answers it
    function _.metaVifi() external => ghostVfNgnHookCore[calledContract] expect address ALL;
    // SAFE: the USDC a hook or the core names, a getter that never reverts; one ghost per contract answers it
    function _.usdc() external => ghostVfNgnUsdc[calledContract] expect address ALL;
    function oracleGate() external returns (address) envfree;
    // SAFE: the door's rate, staleness and binding reads land on the gate's own views; the rest answer free, no writes
    unresolved external in ViFiFactoryHarness.createCurrency(ViFiFactory.CurrencyParams) => DISPATCH [
        OracleGate.rate(bytes32),
        OracleGate.isStale(bytes32),
        OracleGate.isBound(bytes32)
    ] default NONDET;
}

// The hooks' and the core's answers the door reads, fixed within a rule.
persistent ghost uint64 ghostVfNgnCommitmentLock;
persistent ghost mapping(address => uint64) ghostVfNgnAmplification;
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
    require(p.gamma == 2000000000000000 && p.alphaBps == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(p.ssammFee == 0 && p.vpammFee == 0, "SCOPE: no pool fee, as the config sets");
    require(p.thetaMin == 100000000000000000 && p.ssammA == 1000 && p.vpammTickSpacing == 60,
        "SCOPE: the config's exit-depth floor, amplification and vpAMM spacing");
    require(ghostVfNgnWadScale[p.ssammHook] == 1000000000000, "SCOPE: a six-decimal rwaFiat, as the config's cNGN");
}
