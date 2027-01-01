// Entry file for the amplification rule and its reach. Own file: the gate's rate premise and the check's model.

import "ViFiFactory_create_currency_ngn_point.spec";

// Under via-IR the check's own reads of the hook carry no resolved signature, so the scene's list would answer them
// freely. The check is modelled whole; the replay proves its real upper lock bound and amplification check only.

methods {
    // SAFE: the check word for word, its two reads of the hook answered by the scene's ghosts
    function ViFiFactory._checkssAMMParams(address ssammHook, uint256 signed) internal
        => vfCheckssAMMParamsCVL(ssammHook, signed);
}

// ViFiFactory._checkssAMMParams: reverts unless the hook's lock is within 1 to 90 days and its amplification is the
// signed one.
function vfCheckssAMMParamsCVL(address ssammHook, uint256 signed) {
    if (ghostVfNgnCommitmentLock < 86400 || ghostVfNgnCommitmentLock > 7776000) {
        revert("Factory__CommitmentLockOutOfBounds");
    }
    if (ghostVfNgnAmplification[ssammHook] != signed) {
        revert("Factory__AmplificationMismatch");
    }
}

// The NGN admission as its config writes it, then the premise: the gate serves the config's genesis rate, 1,329.
override function requireTheNgnAdmission(env e, ViFiFactory.CurrencyParams p) {
    setupEnv(e);
    require(oracleGate() == _NgnGate, "TRUSTED: Deploy.genesis builds the factory with the gate");
    require(e.msg.sender == ghostVfNgnKeeper, "SCOPE: the core's bound keeper sends it, as the code demands");
    require(p.currencyName.length == 3, "SCOPE: a three-letter name, as the config's NGN");
    require(p.provision == 100000000000 && p.premium == 66450000000000000000 && p.buffer == 500000000000000000,
        "SCOPE: the config's genesis: a provision of 100,000 USDC, a premium of 66.45, half of it the buffer");
    require(p.gamma == 2000000000000000 && p.alphaBps == 10000,
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault");
    require(p.ssammFee == 0 && p.vpammFee == 0, "SCOPE: no pool fee, as the config sets");
    require(p.thetaMin == 100000000000000000 && p.ssammA == 1000 && p.vpammTickSpacing == 60,
        "SCOPE: the config's exit-depth floor, amplification and vpAMM spacing");
    require(ghostVfNgnWadScale[p.ssammHook] == 1000000000000, "SCOPE: a six-decimal rwaFiat, as the config's cNGN");
    // createCurrency's one rate check, require(oR != 0 && !isStale(id)), passes any fresh nonzero rate
    require(_NgnGate.rate(e, keccak256(p.currencyName)) == 1329000000000000000000,
        "UNSAFE: the gate serves the config's genesis rate, 1,329");
}

// NOTE: The rule as written, at the gate's genesis rate, the amplification check by its model.
use rule hlVfACompletedCreationAtTheNgnPointTookTheSignedAmplification;

// NOTE: The reach as written, at the gate's genesis rate, the amplification check by its model.
use rule rcVfCreateCurrencyCanReturnAtTheNgnPoint;
