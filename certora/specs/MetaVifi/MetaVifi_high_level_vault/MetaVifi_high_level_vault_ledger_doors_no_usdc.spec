// The vault's fee and reservation calls move no USDC. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// The three vault functions that only write the books: the manager fee and the reservation's two moves.
definition VAULT_LEDGER_DOOR_MV(method f) returns bool =
    f.selector == sig:accrueManagerFee(uint256).selector
    || f.selector == sig:reserveFloat(uint256).selector
    || f.selector == sig:releaseFloat(uint256).selector;

// MV-HL-46: the vault's manager fee, reservation and release move no USDC in or out of any account.
rule hlMvVaultLedgerDoorsMoveNoUsdc(env e, method f, calldataarg args, address holder)
filtered { f -> VAULT_LEDGER_DOOR_MV(f) } {
    setupMetaVifiValidState(e);
    mathint balanceBefore = ghostERC20Balances128[_MetaVifi.usdc()][holder];

    f(e, args);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][holder] == balanceBefore, "no USDC balance moves");
}
