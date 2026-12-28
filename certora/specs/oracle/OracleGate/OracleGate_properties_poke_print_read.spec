// When a poke of a registered currency fails: only with OracleZk's own print read. Own file: its own OracleZk model.

import "OracleGate_valid_state.spec";
import "setup/OracleGate_solo.spec";

// The pins on this scene's models; an override binds only in the spec a conf verifies.
override function setupOracleGateModels() {
    setupOracleGateNeighbours();
}

// Whether OracleZk's print read fails, free.
persistent ghost bool ghostOgPrintReadFails;

// The print read of the scene's OracleZk model, which can also fail.
// SAFE: OracleZk.latestPrint fails only with the bound verifier's epoch read, made while a print is stored; a stored
// observed day is never after now
override function ozLatestPrintCVL(address zk, bytes32 currencyId, env e) returns (uint256, uint64) {
    if (ghostOgPrintReadFails) {
        revert("OracleZk's print read reverts");
    }
    require(ghostOzCvlPrintPublishedAt64[zk][currencyId] <= e.block.timestamp,
        "PROVED: printNotStampedAfterNow (OracleZk)");
    return (ghostOzCvlPrintRate256[zk][currencyId], ghostOzCvlPrintPublishedAt64[zk][currencyId]);
}

// --- reverts ---

// OG-RV-07a: a poke of a registered currency fails only if OracleZk's print read fails.
// NOTE: Restates OG-RV-07, whose OracleZk model always answered.
rule rvOgPokeOfTheCurrencyFailsOnlyWithOracleZksPrintRead(env e) {
    setupOracleGateValidState(e);

    _OracleGate.poke@withrevert(e, ghostOgCurrencyId);
    bool reverted = lastReverted;

    assert(reverted => ghostOgPrintReadFails, "a poke of a registered currency fails only with OracleZk's print read");
}

// OG-RV-35: a poke of a registered currency fails whenever OracleZk's print read fails.
rule rvOgPokeFailsWhenOracleZksPrintReadFails(env e) {
    setupOracleGateValidState(e);

    _OracleGate.poke@withrevert(e, ghostOgCurrencyId);
    bool reverted = lastReverted;

    assert(ghostOgPrintReadFails => reverted, "a poke fails with OracleZk's print read");
}
