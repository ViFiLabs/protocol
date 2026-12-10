// A sweep pays the swept rwaFiat to the Issuer and keeps none of it in the core. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// The sweep's rwaFiat leg, read on the Issuer's balance and on the core's own; the scene reads its FT leg elsewhere.

// --- high_level ---

// MS-HL-35: a sweep pays the swept rwaFiat to the Issuer and keeps none of it in the protocol.
rule hlMsSweepPaysTheSweptRwaFiatToTheIssuer(env e, bytes32 id) {
    setupMetaVifiLinkedssAMMHookValidState(e);
    address issuer = ghostMvOneCurrencyIssuer;
    require(issuer != _MetaVifi.poolManager(),
        "SCOPE: the payee is not the PoolManager, whose balance a take to itself leaves unmoved");
    require(issuer != _MetaVifi && issuer != _ssAMMHook,
        "SCOPE: the payee is neither the core, whose own rwaFiat the claim reads, nor the hook, which pays the sweep");

    address fiat = ghostMvOneCurrencyRwaFiat;
    mathint issuerBefore = ghostERC20Balances128[fiat][issuer];
    mathint coreBefore = ghostERC20Balances128[fiat][_MetaVifi];

    uint256 ftToZF;
    uint256 fiatToIssuer;
    ftToZF, fiatToIssuer = _MetaVifi.sweepssAMM(e, id);
    mathint issuerAfter = ghostERC20Balances128[fiat][issuer];
    mathint coreAfter = ghostERC20Balances128[fiat][_MetaVifi];

    assert(issuerAfter - issuerBefore == to_mathint(fiatToIssuer) && coreAfter == coreBefore,
        "the swept real-world fiat goes to the Issuer, and the core keeps none of it");
}
