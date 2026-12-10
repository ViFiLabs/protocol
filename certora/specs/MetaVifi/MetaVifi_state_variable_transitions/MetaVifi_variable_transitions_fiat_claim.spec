// A fiat claim pays the floored quotient. Own file: by topic only; it could join variable_transitions_fiat_claim_books.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-VT-19: a fiat claim pays the floored quotient from the escrow and burns exactly the fiat it names.
rule vtMvAFiatClaimPaysTheFlooredQuotientAndBurnsItsAmount(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);

    bool terminatedBefore = ghostMvOneCurrencyTerminated;
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint fiatSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    uint256 claimRate = require_uint256(ghostMvOneCurrencyLockedD256);

    claimFiat(e, id, fiatAmount);

    // The payout as the library computes it, the same summary on the same inputs.
    mathint paid = mulDivDownCVL(fiatAmount, 1000000000000000000, claimRate) / 1000000000000;

    assert(escrowBefore - ghostMvOneCurrencySU256 == paid, "the escrow falls by exactly the floored quotient");
    assert(fiatSupplyBefore - ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == to_mathint(fiatAmount),
        "the claim burns exactly the fiat it names");
    assert(ghostMvOneCurrencyLockedD256 == to_mathint(claimRate) && ghostMvOneCurrencyTerminated == terminatedBefore,
        "a claim moves neither the claim rate nor the termination");
}
