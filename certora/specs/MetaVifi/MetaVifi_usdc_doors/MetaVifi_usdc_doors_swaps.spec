// The core's USDC, float, fee books and leg mints at the two swap doors. Own file: the baseline scene, both swaps run.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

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

// MV-VT-56: an expansion never lowers the core's USDC balance.
// UNSAFE: it borrows one 100 USDC purchase, read, not run; desk shut, no venue listed; we lose other examples
rule vtMvAnExpansionNeverLowersTheCoresUsdc(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector } {
    SETUP_MV(e, e);

    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];

    f(e, args);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] >= usdcBefore,
        "an expansion pays no USDC out of the core");
}

// MV-HL-140: a contraction lowers the core's USDC balance by at most the payout it returns.
rule hlMvAContractionLowersTheCoresUsdcByAtMostItsPayout(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    SETUP_MV(e, e);

    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = contraction(e, id, amount, recipient, data);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] >= usdcBefore - usdcOut,
        "a contraction pays out of the core no more USDC than its payout");
}

// MV-VT-61: an expansion or contraction never lowers the vault's fee book or the rent book.
rule vtMvASwapNeverLowersAFeeBook(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector
        || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
} {
    SETUP_MV(e, e);

    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    f(e, args);

    assert(ghostMvOneCurrencyQU256 >= vaultFeesBefore, "a swap never lowers the vault's fee book");
    assert(ghostMvOneCurrencyBU256 >= rentBookBefore, "a swap never lowers the rent book");
}

// MV-VT-66: an expansion or contraction mints and burns FT and RT only at the core.
rule vtMvASwapMintsAndBurnsTheLegsAtTheCoreOnly(env e, method f, calldataarg args)
filtered {
    f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector
        || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
} {
    SETUP_MV(e, e);
    require(!ghostLegForeignMint && !ghostLegForeignBurn, "SCOPE: the leg records start clear");

    f(e, args);

    assert(!ghostLegForeignMint, "a swap mints a leg only to the core");
    assert(!ghostLegForeignBurn, "a swap burns a leg only from the core");
}

// MV-VT-70: an expansion never raises the float.
// UNSAFE: it borrows one 100 USDC purchase, read, not run; desk shut, no venue listed; we lose other examples
rule vtMvAnExpansionNeverRaisesTheFloat(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:expansion(bytes32, int256, address, bytes).selector } {
    SETUP_MV(e, e);

    mathint floatBefore = ghostMvAU256;

    f(e, args);

    assert(ghostMvAU256 <= floatBefore, "an expansion books none of its USDC into the float");
}

// MV-VT-71: a contraction never raises the float.
rule vtMvAContractionNeverRaisesTheFloat(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:contraction(bytes32, int256, address, bytes).selector } {
    SETUP_MV(e, e);

    mathint floatBefore = ghostMvAU256;

    f(e, args);

    assert(ghostMvAU256 <= floatBefore, "a contraction books nothing into the float");
}
