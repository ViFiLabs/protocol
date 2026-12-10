// A seed's fiat follows the record; its rwaFiat is that fiat rounded up, and can land above it. Own file: it runs on the factory harness.

import "setup/ViFiFactory_base.spec";

// --- unit_tests ---

// VF-UT-01: the seed's fiat is construct's figure over the record's provision in WAD, rate, premium and buffer.
rule utVfSeedFiatIsConstructOverTheRecordsFields(env e, bytes32 id) {
    setupViFiFactory(e);

    uint256 fiat;
    uint256 rwaAmount;
    fiat, rwaAmount = seedAmounts(e, id);

    uint256 provisionWad = require_uint256(_Record.provisionOf(e, id) * 10^12);
    uint256 xR;
    uint256 f0;
    uint256 yF;
    uint256 wF;
    uint256 zF;
    uint256 cU;
    xR, f0, yF, wF, zF, cU = _Math.construct@withrevert(e, provisionWad, _Record.genesisOrOf(e, id),
        _Record.premiumOf(e, id), _Record.bufferOf(e, id));

    assert(!lastReverted && fiat == wF, "the seed's fiat is construct's over the record's fields");
}

// VF-UT-02: the seed's rwaFiat is its fiat in the rwaFiat token's frozen scale, rounded up.
rule utVfSeedRwaFiatIsTheFiatInTheLegsScaleRoundedUp(env e, bytes32 id) {
    setupViFiFactory(e);

    uint256 fiat;
    uint256 rwaAmount;
    fiat, rwaAmount = seedAmounts(e, id);

    address h = _Record.ssammHooksOf(e, id);
    bool ftIsCurrency0 = _Record.ssammCurrency0Of(e, id) == _Record.ftOf(e, id);
    mathint scale = ftIsCurrency0 ? ghostVfWadScale1[h] : ghostVfWadScale0[h];

    assert(rwaAmount * scale >= fiat, "the rwaFiat is worth at least the fiat");
    assert(rwaAmount > 0 => (rwaAmount - 1) * scale < fiat, "the rwaFiat is under one unit above the fiat");
}

// --- reachability ---

// VF-RC-01: a seed can round its rwaFiat up, strictly above the fiat's value.
rule rcVfASeedRoundsItsRwaFiatUp(env e, bytes32 id) {
    setupViFiFactory(e);

    uint256 fiat;
    uint256 rwaAmount;
    fiat, rwaAmount = seedAmounts(e, id);

    address h = _Record.ssammHooksOf(e, id);
    bool ftIsCurrency0 = _Record.ssammCurrency0Of(e, id) == _Record.ftOf(e, id);
    mathint scale = ftIsCurrency0 ? ghostVfWadScale1[h] : ghostVfWadScale0[h];

    satisfy(fiat > 0 && rwaAmount * scale > fiat, "a seed rounds its rwaFiat up");
}
