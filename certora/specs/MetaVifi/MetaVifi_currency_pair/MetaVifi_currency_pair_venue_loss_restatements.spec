// The pair's door rules restated for the venue loss on a payout. Own file: new rules, so the old files keep their runs.

import "../setup/currency/MetaVifi_currency_pair_variable_transitions_door_groups_definitions.spec";
import "MetaVifi_currency_pair_state_transitions.spec";
import "../setup/venues/MetaVifi_venue_loss_past_float.spec";

// The two swap functions, which the pair lane's list of functions that take an id leaves out.
definition SWAP_DOOR_MV(method f) returns bool =
    f.selector == sig:expansion(bytes32, int256, address, bytes).selector
    || f.selector == sig:contraction(bytes32, int256, address, bytes).selector;

// --- variable_transitions ---

// MV-VT-20d: short of termination, one currency's call costs the other only venue loss past the float.
// NOTE: MV-VT-20 restated: the code books a payout's venue loss past the free float against every live currency's
// hub, vault fee book and escrow, never a rent book.
// UNSAFE: swaps, terminations, registerCurrency, setOtcPrices, setThetaMin are not checked; we lose a break in them
rule vtMvDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat(env e, method f, bytes32 a, bytes32 b)
filtered { f -> ID_DOOR_MV(f) } {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    setupMvVenueLossRecord();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    callWithId(e, f, a);

    assert(ghostMvCurrencyBU256[b] == rentBookBefore, "a door for one currency keeps the other's rent book");
    assert(ghostMvCurrencySU256[b] <= escrowBefore && ghostMvCurrencyHU256[b] <= hubBefore
        && ghostMvCurrencyQU256[b] <= vaultFeesBefore, "the other's escrow, hub and vault fee book never rise");
    assert((escrowBefore - ghostMvCurrencySU256[b]) + (hubBefore - ghostMvCurrencyHU256[b])
        + (vaultFeesBefore - ghostMvCurrencyQU256[b]) <= MV_VENUE_LOSS_PAST_FLOAT(),
        "they fall in all by at most the venue loss the free float leaves");
}

// MV-VT-20e: one currency's claim or Guarantor call costs the other only venue loss past the float.
// NOTE: MV-VT-20b restated: the code books a payout's venue loss past the free float against every live currency's
// hub, vault fee book and escrow, never a rent book.
rule vtMvAClaimDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat(env e, method f, bytes32 a, bytes32 b)
filtered { f -> ID_DOOR_GUARANTOR_MV(f) } {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    setupMvVenueLossRecord();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    callWithId(e, f, a);

    assert(ghostMvCurrencyBU256[b] == rentBookBefore, "a door for one currency keeps the other's rent book");
    assert(ghostMvCurrencySU256[b] <= escrowBefore && ghostMvCurrencyHU256[b] <= hubBefore
        && ghostMvCurrencyQU256[b] <= vaultFeesBefore, "the other's escrow, hub and vault fee book never rise");
    assert((escrowBefore - ghostMvCurrencySU256[b]) + (hubBefore - ghostMvCurrencyHU256[b])
        + (vaultFeesBefore - ghostMvCurrencyQU256[b]) <= MV_VENUE_LOSS_PAST_FLOAT(),
        "they fall in all by at most the venue loss the free float leaves");
}

// MV-VT-24b: one currency's swap costs the other only venue loss past the float, never rent.
// NOTE: MV-VT-24 restated: the code books a payout's venue loss past the free float against every live currency's
// hub, vault fee book and escrow, never a rent book.
rule vtMvASwapDoorForOneIdTakesFromTheOtherAtMostTheVenueLossPastTheFloat(env e, method f, bytes32 a, bytes32 b,
    int256 amount, address recipient, bytes data) filtered { f -> SWAP_DOOR_MV(f) } {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    setupMvVenueLossRecord();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    if (f.selector == sig:expansion(bytes32, int256, address, bytes).selector) {
        _MetaVifi.expansion(e, a, amount, recipient, data);
    } else {
        _MetaVifi.contraction(e, a, amount, recipient, data);
    }

    assert(ghostMvCurrencyBU256[b] == rentBookBefore, "a door for one currency keeps the other's rent book");
    assert(ghostMvCurrencySU256[b] <= escrowBefore && ghostMvCurrencyHU256[b] <= hubBefore
        && ghostMvCurrencyQU256[b] <= vaultFeesBefore, "the other's escrow, hub and vault fee book never rise");
    assert((escrowBefore - ghostMvCurrencySU256[b]) + (hubBefore - ghostMvCurrencyHU256[b])
        + (vaultFeesBefore - ghostMvCurrencyQU256[b]) <= MV_VENUE_LOSS_PAST_FLOAT(),
        "they fall in all by at most the venue loss the free float leaves");
}

// MV-VT-25b: past its payout, a fiat claim costs both currencies only venue loss past the float.
// NOTE: MV-VT-25 restated: the code books a payout's venue loss past the free float against every live currency's
// hub, vault fee book and escrow, never a rent book.
rule vtMvAFiatClaimTakesPastItsPayoutAtMostTheVenueLossPastTheFloat(env e, bytes32 a, bytes32 b,
    uint256 fiatAmount)
{
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    setupMvVenueLossRecord();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint ownEscrowBefore = ghostMvCurrencySU256[a];
    mathint ownHubBefore = ghostMvCurrencyHU256[a];
    mathint ownVaultFeesBefore = ghostMvCurrencyQU256[a];
    mathint ownRentBookBefore = ghostMvCurrencyBU256[a];
    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    uint256 paid = _MetaVifi.claimFiat(e, a, fiatAmount);

    mathint ownCut = (ownEscrowBefore - paid - ghostMvCurrencySU256[a]) + (ownHubBefore - ghostMvCurrencyHU256[a])
        + (ownVaultFeesBefore - ghostMvCurrencyQU256[a]);
    mathint otherCut = (escrowBefore - ghostMvCurrencySU256[b]) + (hubBefore - ghostMvCurrencyHU256[b])
        + (vaultFeesBefore - ghostMvCurrencyQU256[b]);

    assert(ghostMvCurrencyBU256[a] == ownRentBookBefore && ghostMvCurrencyBU256[b] == rentBookBefore,
        "a fiat claim keeps both rent books");
    assert(ghostMvCurrencySU256[a] <= ownEscrowBefore - paid && ghostMvCurrencyHU256[a] <= ownHubBefore
        && ghostMvCurrencyQU256[a] <= ownVaultFeesBefore,
        "its escrow falls by at least the payout, and its hub and vault fee book never rise");
    assert(ghostMvCurrencySU256[b] <= escrowBefore && ghostMvCurrencyHU256[b] <= hubBefore
        && ghostMvCurrencyQU256[b] <= vaultFeesBefore, "the other's escrow, hub and vault fee book never rise");
    assert(ownCut + otherCut <= MV_VENUE_LOSS_PAST_FLOAT(),
        "past the payout, the books fall in all by at most the venue loss the free float leaves");
}

// MV-VT-26b: a rent claim costs books other than its rent only venue loss past the float.
// NOTE: MV-VT-26 restated: the code books a payout's venue loss past the free float against every live currency's
// hub, vault fee book and escrow, never a rent book.
rule vtMvARentClaimTakesFromTheOtherBooksAtMostTheVenueLossPastTheFloat(env e, bytes32 a, bytes32 b, address holder) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    setupMvVenueLossRecord();
    require(VALID_CURRENCY(a) && VALID_CURRENCY(b) && a != b, "SCOPE: a door on one registered id, read on the other");

    mathint ownEscrowBefore = ghostMvCurrencySU256[a];
    mathint ownHubBefore = ghostMvCurrencyHU256[a];
    mathint ownVaultFeesBefore = ghostMvCurrencyQU256[a];
    mathint ownRentBookBefore = ghostMvCurrencyBU256[a];
    mathint escrowBefore = ghostMvCurrencySU256[b];
    mathint hubBefore = ghostMvCurrencyHU256[b];
    mathint vaultFeesBefore = ghostMvCurrencyQU256[b];
    mathint rentBookBefore = ghostMvCurrencyBU256[b];

    uint256 paid = _MetaVifi.claimRent(e, a, holder);

    mathint ownCut = (ownEscrowBefore - ghostMvCurrencySU256[a]) + (ownHubBefore - ghostMvCurrencyHU256[a])
        + (ownVaultFeesBefore - ghostMvCurrencyQU256[a]);
    mathint otherCut = (escrowBefore - ghostMvCurrencySU256[b]) + (hubBefore - ghostMvCurrencyHU256[b])
        + (vaultFeesBefore - ghostMvCurrencyQU256[b]);

    assert(ghostMvCurrencyBU256[a] == ownRentBookBefore - paid && ghostMvCurrencyBU256[b] == rentBookBefore,
        "its rent book falls by exactly the payout and the other's stays");
    assert(ghostMvCurrencySU256[a] <= ownEscrowBefore && ghostMvCurrencyHU256[a] <= ownHubBefore
        && ghostMvCurrencyQU256[a] <= ownVaultFeesBefore, "its escrow, hub and vault fee book never rise");
    assert(ghostMvCurrencySU256[b] <= escrowBefore && ghostMvCurrencyHU256[b] <= hubBefore
        && ghostMvCurrencyQU256[b] <= vaultFeesBefore, "the other's escrow, hub and vault fee book never rise");
    assert(ownCut + otherCut <= MV_VENUE_LOSS_PAST_FLOAT(),
        "the escrow, hub and vault fee books fall in all by at most the venue loss the free float leaves");
}
