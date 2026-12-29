// The write-down's value check and its witness with the raise as a stand-in. Own file: with the raise as written both
// pass the prover's size limit.

import "MetaVifi_venues_issue_restatements.spec";
import "../setup/venues/MetaVifi_venues_write_down_raise_stand_in_definitions.spec";
import "../setup/venues/MetaVifi_venues_write_down_trusted_read_raise_stand_in_definitions.spec";
import "../setup/venues/MetaVifi_venues_write_down_example_definitions.spec";

// --- reverts ---

use rule rvMvAWriteDownRefusesAValueNotBelowTheWatermark;

// --- reachability ---

// MV-RC-271a: a write-down can complete without entering the raise.
// UNSAFE: one venue silent for six days, written down from 200,000 to 150,000 USDC.
rule rcMvAWriteDownCanCompleteWithoutTheRaise(env e, address venue, uint256 w, bytes32 evidence) {
    setupMvWriteDown(e);
    setupMvWriteDownExample(e, venue, w);
    require(!ghostMvWriteDownRaiseEntered, "SAFE: the record starts unset, before the call");

    _MetaVifi.writeDown(e, venue, w, evidence);

    satisfy(!ghostMvWriteDownRaiseEntered, "the Curator's write-down can go through with no raise");
}
