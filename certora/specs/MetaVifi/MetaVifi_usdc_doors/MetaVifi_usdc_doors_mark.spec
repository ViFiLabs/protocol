// The core's USDC, float, fee books and legs at the mark, the loss and a close. Own file: the mark scene runs them.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/termination/MetaVifi_mark_termination_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/termination/MetaVifi_mark_termination_cuts.spec";

// The PoolManager model's removal tie is off in this file: the pull runs as written, bounded by what the model pays.
override function pmCoreRemovalBeforeCVL(address caller, address currency0, address currency1, mathint liquidityDelta)
    returns bool {
    return false;
}

// The legs' mint and burn records, written only by the two overrides below.
persistent ghost bool ghostLegForeignMint;
persistent ghost bool ghostLegForeignBurn;

// The leg model's mint summary word for word, with the record of a mint to an address but its core's
override function mintSplitLegCVL(address leg, address caller, address to, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core mints");
    require(mintERC20CVL(leg, to, amount), "ASSERT: the leg's mint succeeds");
    ghostLegForeignMint = ghostLegForeignMint || to != caller;
}

// The leg model's burn summary word for word, with the record of a burn from an address but its core's
override function burnSplitLegCVL(address leg, address caller, address from, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core burns");
    require(burnERC20CVL(leg, from, amount), "ASSERT: the leg's burn succeeds");
    ghostLegForeignBurn = ghostLegForeignBurn || from != caller;
}

// MV-VT-58: a yield mark or a loss realization never lowers the core's USDC balance.
// UNSAFE: the yield mark, a raise's hub write-down and depth removal write nothing here; we lose their writes
rule vtMvAMarkOrALossRealizationNeverLowersTheCoresUsdc(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:markYield().selector || f.selector == sig:realizeForLoss().selector } {
    SETUP_MV(e, e);

    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];

    f(e, args);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] >= usdcBefore,
        "a mark or a loss realization pays no USDC out of the core");
}

// MV-VT-59: an enforced termination never lowers the core's USDC balance.
rule vtMvAnEnforcedTerminationNeverLowersTheCoresUsdc(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:enforceTermination(bytes32).selector } {
    SETUP_MV(e, e);

    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];

    f(e, args);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] >= usdcBefore,
        "an enforced termination pays no USDC out of the core");
}

// MV-VT-63: a mark or loss realization never raises the vault's fee book or the rent book.
// UNSAFE: the yield mark, a raise's hub write-down and depth removal write nothing here; we lose their writes
rule vtMvAMarkOrALossRealizationNeverRaisesAFeeBook(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:markYield().selector || f.selector == sig:realizeForLoss().selector } {
    SETUP_MV(e, e);

    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    f(e, args);

    assert(ghostMvOneCurrencyQU256 <= vaultFeesBefore, "a mark or a loss never raises the vault's fee book");
    assert(ghostMvOneCurrencyBU256 <= rentBookBefore, "a mark or a loss never raises the rent book");
}

// MV-VT-64: a declared or enforced termination never raises the vault's fee book or the rent book.
// NOTE: In the example the pool pays 0 for the position the close removes. That is a free answer; the code would not
// give it there. The step it skips, the token transfer out of the pool, writes neither fee book. With the real payout
// the close also goes through and ends with the same fee books, by a recomputation and not by a run. The yield mark's
// answer of 0 is free too and changes only the float.
rule vtMvATerminationNeverRaisesAFeeBook(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:declareTermination(bytes32).selector
        || f.selector == sig:enforceTermination(bytes32).selector
} {
    SETUP_MV(e, e);

    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    f(e, args);

    assert(ghostMvOneCurrencyQU256 <= vaultFeesBefore, "a termination never raises the vault's fee book");
    assert(ghostMvOneCurrencyBU256 <= rentBookBefore, "a termination never raises the rent book");
}

// MV-HL-141: a declared termination empties the currency's vault fee book.
rule hlMvADeclaredTerminationEmptiesTheVaultsFeeBook(env e, bytes32 id) {
    SETUP_MV(e, e);

    declareTermination(e, id);

    assert(ghostMvOneCurrencyQU256 == 0, "a declared termination moves the whole vault fee book out of it");
}

// MV-VT-68: a mark or loss realization mints and burns FT and RT only at the core.
// UNSAFE: the yield mark, a raise's hub write-down and depth removal write nothing here; we lose their writes
rule vtMvAMarkOrALossRealizationMintsAndBurnsTheLegsAtTheCoreOnly(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:markYield().selector || f.selector == sig:realizeForLoss().selector } {
    SETUP_MV(e, e);
    require(!ghostLegForeignMint && !ghostLegForeignBurn, "SCOPE: the leg records start clear");

    f(e, args);

    assert(!ghostLegForeignMint, "a mark or a loss mints a leg only to the core");
    assert(!ghostLegForeignBurn, "a mark or a loss burns a leg only from the core");
}

// MV-VT-69: a declared or enforced termination mints and burns FT and RT only at the core.
rule vtMvATerminationMintsAndBurnsTheLegsAtTheCoreOnly(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:declareTermination(bytes32).selector
        || f.selector == sig:enforceTermination(bytes32).selector
} {
    SETUP_MV(e, e);
    require(!ghostLegForeignMint && !ghostLegForeignBurn, "SCOPE: the leg records start clear");

    f(e, args);

    assert(!ghostLegForeignMint, "a termination mints a leg only to the core");
    assert(!ghostLegForeignBurn, "a termination burns a leg only from the core");
}

// MV-VT-72: a loss realization raises the float only when it closes a currency.
// UNSAFE: the yield mark, a raise's hub write-down and depth removal write nothing here; we lose their writes
rule vtMvALossRealizationRaisesTheFloatOnlyByAClose(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:realizeForLoss().selector } {
    SETUP_MV(e, e);

    mathint floatBefore = ghostMvAU256;
    bool terminatedBefore = ghostMvOneCurrencyTerminated;

    f(e, args);

    assert(ghostMvAU256 > floatBefore => !terminatedBefore && ghostMvOneCurrencyTerminated,
        "a loss lifts the float only by the take of a currency it closes");
}
