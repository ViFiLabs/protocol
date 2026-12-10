// A completed creation at the NGN point returns the hash of its name, at the genesis rate. Own file: that premise.

import "ViFiFactory_create_currency_ngn_point.spec";

// The NGN admission as its config writes it, then the premise: the gate serves the config's genesis rate, 1,329.
override function requireTheNgnAdmission(env e, ViFiFactory.CurrencyParams p) {
    setupEnv(e);
    require(oracleGate() == _NgnGate, "TRUSTED: Deploy.genesis builds the factory with the gate");
    require(e.msg.sender == ghostVfNgnKeeper, "SCOPE: the core's bound keeper sends it, as the code demands");
    require(p.currencyName.length == 3, "SCOPE: a three-letter name, as the config's NGN");
    require(p.provision == 100000000000 && p.premium == 66450000000000000000 && p.buffer == 500000000000000000,
        "SCOPE: the config's genesis: a provision of 100,000 USDC, a premium of 66.45, half of it the buffer");
    require(p.gamma == 0 && p.alphaBps == 10000 && p.ssammFee == 0 && p.vpammFee == 0,
        "SCOPE: no fee, the split at its ceiling and no pool fee, as the config sets");
    require(p.thetaMin == 100000000000000000 && p.ssammA == 1000 && p.vpammTickSpacing == 60,
        "SCOPE: the config's exit-depth floor, amplification and vpAMM spacing");
    require(ghostVfNgnWadScale[p.ssammHook] == 1000000000000, "SCOPE: a six-decimal rwaFiat, as the config's cNGN");
    // createCurrency's one rate check, require(oR != 0 && !isStale(id)), passes any fresh nonzero rate
    require(_NgnGate.rate(e, keccak256(p.currencyName)) == 1329000000000000000000,
        "UNSAFE: the gate serves the config's genesis rate, 1,329");
}

// Runs, as written, the creation's reach over the admission above, beside the rule below.
use rule rcVfCreateCurrencyCanReturnAtTheNgnPoint;

// --- unit_tests ---

// VF-UT-07: with the gate serving the config's genesis rate, a completed createCurrency at the NGN point returns the
// keccak256 hash of its name as its id.
rule utVfACompletedCreationAtTheNgnPointReturnsTheHashOfItsName(env e, ViFiFactory.CurrencyParams p) {
    requireTheNgnAdmission(e, p);

    bytes32 id = createCurrency(e, p);

    assert(id == keccak256(p.currencyName), "a currency's id is the hash of its name alone");
}
