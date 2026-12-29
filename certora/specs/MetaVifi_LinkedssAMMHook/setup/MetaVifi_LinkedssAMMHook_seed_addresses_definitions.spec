// The Issuer's seed at addresses a deployment can have, and the salt the core gives the Issuer.

import "MetaVifi_LinkedssAMMHook_guarantor_examples_definitions.spec";

methods {
    // SCOPE: _salt for one owner alone, the Issuer; for it the value is the code's own, the address as a word
    function GuarantorLib._salt(address owner) internal returns (bytes32) => msSeedIssuerSaltCVL(owner);
}

function msSeedIssuerSaltCVL(address owner) returns bytes32 {
    require(owner == ghostMvOneCurrencyIssuer, "SCOPE: the keeper names the Issuer as the seed's owner");
    return to_bytes32(require_uint256(to_mathint(owner)));
}

// Both legs of the seed as the pool's depth formula gets them.
function msSeedBothLegs(uint256 x, uint256 y) {
    require(to_mathint(x) == MS_SEED_FT() && to_mathint(y) == MS_SEED_RWA_FIAT() * 1000000000000,
        "SCOPE: the keeper deposits both legs of the seed, 13,954,500 each");
}

// The seed's start with every contract of the scene at an address of its own.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsSeedStartAtItsOwnAddresses(env e, address issuer) {
    setupMsSeedExampleStart(e, issuer);
    msEveryContractApart();
}
