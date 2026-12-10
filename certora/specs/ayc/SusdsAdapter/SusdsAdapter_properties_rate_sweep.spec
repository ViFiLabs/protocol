// A sweep with no basis pays the core the whole worth of its sUSDS and leaves none, and can pay above zero. Own file: its own definitions.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";
import "setup/SusdsAdapter_properties_rate_sweep_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The core's sweep of an sUSDS venue with no basis, as its delisting makes it, over PSM3 priced at one rate per block.

// --- unit_tests ---

// SA-UT-10a: a sweep of the sUSDS venue with no basis pays the core the whole worth of its sUSDS and leaves none.
rule utAySusdsASweepWithNoBasisPaysTheCoreAllItsSusdsIsWorth(env e) {
    setupBaseAYCAdapterValidState(e);
    requireASusdsSweepByTheCore(e);

    address usdc = _SusdsAdapter.usdc();
    address core = _SusdsAdapter.metaVifi();
    mathint worth = grossValueOfTheAdaptersSusds(e);
    bool terms = saSweepTerms(e, worth, usdc);

    uint256 paid = _SusdsAdapter.sweep@withrevert(e, core);
    bool reverted = lastReverted;
    mathint left = grossValueOfTheAdaptersSusds(e);

    assert(terms => !reverted && to_mathint(paid) == worth && left == 0,
        "the delisting's sweep hands the core the whole value its sUSDS held");
}

// --- reachability ---

// SA-RC-07a: a sweep of the sUSDS venue with no basis can pay the core a value above zero.
rule rcAySusdsASweepWithNoBasisCanPayTheCoreAValueAboveZero(env e) {
    setupBaseAYCAdapterValidState(e);
    requireASusdsSweepByTheCore(e);

    address core = _SusdsAdapter.metaVifi();
    mathint worth = grossValueOfTheAdaptersSusds(e);

    uint256 paid = _SusdsAdapter.sweep(e, core);

    satisfy(worth > 0 && to_mathint(paid) == worth, "the delisting's sweep can hand the core sUSDS of some value");
}
