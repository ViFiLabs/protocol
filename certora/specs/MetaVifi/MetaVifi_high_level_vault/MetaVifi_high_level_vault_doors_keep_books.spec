// A vault call moves none of a currency's books. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// The five functions the vault writes through: the deposit and the draw of the float, the manager fee, and the
// reservation's two moves.
definition VAULT_WRITE_DOOR_MV(method f) returns bool =
    f.selector == sig:putFloat(uint256).selector
    || f.selector == sig:drawFloat(uint256).selector
    || f.selector == sig:accrueManagerFee(uint256).selector
    || f.selector == sig:reserveFloat(uint256).selector
    || f.selector == sig:releaseFloat(uint256).selector;

// MV-HL-36: a vault call into the core moves none of a currency's books nor the Guarantors' rent index.
rule hlMvVaultCallsMoveNoCurrencyBook(env e, method f, calldataarg args) filtered { f -> VAULT_WRITE_DOOR_MV(f) } {
    setupMetaVifiValidState(e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint parkedFiatBefore = ghostMvOneCurrencyZF256;
    mathint parkedRedemptionBefore = ghostMvOneCurrencyZR256;
    mathint pooledRedemptionBefore = ghostMvOneCurrencyXR256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeeBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;
    mathint rentIndexBefore = ghostMvOneRentPerShare256;

    f(e, args);

    assert(ghostMvOneCurrencySU256 == escrowBefore && ghostMvOneCurrencyZF256 == parkedFiatBefore
        && ghostMvOneCurrencyZR256 == parkedRedemptionBefore && ghostMvOneCurrencyXR256 == pooledRedemptionBefore
        && ghostMvOneCurrencyHU256 == hubBefore && ghostMvOneCurrencyQU256 == vaultFeeBefore
        && ghostMvOneCurrencyBU256 == rentBookBefore && ghostMvOneRentPerShare256 == rentIndexBefore,
        "every book of the currency and its rent index stays as it was");
}
