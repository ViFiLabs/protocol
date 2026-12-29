// The Issuer's seed witness differs whenever a currency parameter or the genesis rate differs. Own file: its own witness model.

import "setup/VifiKeeper_seed_witness_definitions.spec";

using VifiKeeperWitnessHarness as _VkWitness;

methods {
    function _VkWitness.currencyNameHashExt(string) external returns (bytes32) envfree;
}

// --- high_level ---

// VK-HL-67: the Issuer's seed witness differs whenever a currency parameter or the genesis rate differs.
// NOTE: The rule sets the rate of each read, and the name enters by its hash.
rule hlVkTheSeedWitnessBindsEveryParameterAndTheRate(env e, ViFiFactory.CurrencyParams p,
    ViFiFactory.CurrencyParams q, bytes32 id, uint256 rateP, uint256 rateQ)
{
    ghostVkWitnessRate256 = rateP;
    bytes32 witnessP = _VkWitness.seedConsentHashExt(e, p, id);
    ghostVkWitnessRate256 = rateQ;
    bytes32 witnessQ = _VkWitness.seedConsentHashExt(e, q, id);

    bool sameName = _VkWitness.currencyNameHashExt(p.currencyName)
        == _VkWitness.currencyNameHashExt(q.currencyName);
    bool sameLegs = p.rwaFiat == q.rwaFiat && p.rateSource == q.rateSource && p.issuer == q.issuer;
    bool sameGenesis = p.provision == q.provision && p.premium == q.premium && p.buffer == q.buffer
        && p.gamma == q.gamma && p.thetaMin == q.thetaMin && p.alphaBps == q.alphaBps;
    bool samePools = p.ssammA == q.ssammA && p.ssammFee == q.ssammFee && p.ssammHook == q.ssammHook
        && p.varqHook == q.varqHook && p.vpammFee == q.vpammFee && p.vpammTickSpacing == q.vpammTickSpacing;

    assert(witnessP == witnessQ => sameName && sameLegs && sameGenesis && samePools && rateP == rateQ,
        "one witness binds every parameter and the rate");
}
