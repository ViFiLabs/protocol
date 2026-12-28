// What a fiat claim burns and keeps. Own file: one door, apart from the transition runs.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-HL-108: a fiat claim burns exactly the fiat it names.
// UNSAFE: checked with one registered currency; we lose a second one
rule hlMvAFiatClaimBurnsExactlyTheFiatItNames(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    claimFiat(e, id, fiatAmount);

    assert(fiatSupplyBefore - ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == to_mathint(fiatAmount),
        "the claim burns exactly the fiat it names");
}

// MV-HL-109: a fiat claim moves neither the claim rate nor the termination.
// UNSAFE: checked with one registered currency; we lose a second one
rule hlMvAFiatClaimMovesNeitherTheClaimRateNorTheTermination(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint claimRate = ghostMvOneCurrencyLockedD256;

    claimFiat(e, id, fiatAmount);

    assert(ghostMvOneCurrencyLockedD256 == claimRate && ghostMvOneCurrencyTerminated == terminatedBefore,
        "a claim moves neither the claim rate nor the termination");
}
