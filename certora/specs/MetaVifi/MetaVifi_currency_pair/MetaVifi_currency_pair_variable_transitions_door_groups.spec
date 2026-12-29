// Each call group keeps the other currency's escrow, hub and fee books. Own file: its own definitions file of the call groups.

import "../setup/currency/MetaVifi_currency_pair_variable_transitions_door_groups_definitions.spec";

// MV-VT-20a: an airlock or depth call for one currency leaves the other's escrow, hub and fees.
rule vtMvAnAirlockDoorForOneIdLeavesTheOther(env e, method f, bytes32 a, bytes32 b)
filtered { f -> ID_DOOR_AIRLOCK_MV(f) } {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    callWithId(e, f, a);

    assert(ghostMvCurrencySU256[b] == escrowBefore && ghostMvCurrencyHU256[b] == hubBefore,
        "a door for one currency leaves the other's escrow and hub");
    assert(ghostMvCurrencyQU256[b] == vaultFeesBefore && ghostMvCurrencyBU256[b] == rentBookBefore,
        "a door for one currency leaves the other's two fee books");
}

// MV-VT-20b: a claim or Guarantor call for one currency leaves another's escrow, hub and fee books.
rule vtMvAClaimDoorForOneIdLeavesTheOther(env e, method f, bytes32 a, bytes32 b)
filtered { f -> ID_DOOR_GUARANTOR_MV(f) } {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    callWithId(e, f, a);

    assert(ghostMvCurrencySU256[b] == escrowBefore && ghostMvCurrencyHU256[b] == hubBefore,
        "a door for one currency leaves the other's escrow and hub");
    assert(ghostMvCurrencyQU256[b] == vaultFeesBefore && ghostMvCurrencyBU256[b] == rentBookBefore,
        "a door for one currency leaves the other's two fee books");
}

// MV-VT-20c: one currency's co-sign, pause, fee split, OTC floor or theta sync leaves another's dollar books.
// UNSAFE: setOtcPrices and setThetaMin are not checked
rule vtMvAGovernanceDoorForOneIdLeavesTheOther(env e, method f, bytes32 a, bytes32 b)
filtered { f -> ID_DOOR_GOVERNANCE_MV(f) } {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    callWithId(e, f, a);

    assert(ghostMvCurrencySU256[b] == escrowBefore && ghostMvCurrencyHU256[b] == hubBefore,
        "a door for one currency leaves the other's escrow and hub");
    assert(ghostMvCurrencyQU256[b] == vaultFeesBefore && ghostMvCurrencyBU256[b] == rentBookBefore,
        "a door for one currency leaves the other's two fee books");
}
