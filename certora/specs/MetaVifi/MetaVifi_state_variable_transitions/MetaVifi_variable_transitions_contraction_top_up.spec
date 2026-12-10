// A contraction's venue top-up and its currency's books. Own file: its own model of the swap step.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/libmodels/VARQLib_model.spec";

// --- unit_tests ---

// MV-UT-59a: a contraction's venue top-up moves none of its currency's escrow, hub, fee or rent books.
// NOTE: The swap step writes nothing here: the function's own top-up is read alone.
rule utMvAContractionsVenueTopUpLeavesItsCurrencysBooks(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    SETUP_MV(e, e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    contraction(e, id, amount, recipient, data);

    assert(ghostMvOneCurrencySU256 == escrowBefore && ghostMvOneCurrencyHU256 == hubBefore,
        "the escrow and the hub stay where they were");
    assert(ghostMvOneCurrencyQU256 == vaultFeesBefore && ghostMvOneCurrencyBU256 == rentBookBefore,
        "the vault's fee book and the rent book stay where they were");
}
