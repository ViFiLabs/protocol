// The core's USDC, fee books and leg mints at a registration. Own file: the genesis scene, where a registration runs.

import "../MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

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

// The registration door's lane: the call at the id the scene's second slot holds, as the genesis scene registers;
// a free id would leave the two slots the books are modelled on. Any other door runs with free arguments.
function registrationLaneAtTheGenesisId(method f, env e, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
{
    if (f.selector == sig:registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256).selector) {
        registerCurrency(e, ghostMvGenesisCurrencyId, c, g, thetaMin);
    } else {
        calldataarg args;
        f(e, args);
    }
}

// MV-VT-60: a currency registration never lowers the core's USDC balance.
rule vtMvARegistrationNeverLowersTheCoresUsdc(env e, method f, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
filtered {
    f -> f.selector == sig:registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256).selector
} {
    setupMetaVifiCurrencyGenesisUnzeroed(e);

    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];

    registrationLaneAtTheGenesisId(f, e, c, g, thetaMin);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] >= usdcBefore,
        "a registration pays no USDC out of the core");
}

// MV-VT-62: a registration leaves an already registered currency's vault fee book and rent book unmoved.
rule vtMvARegistrationLeavesTheRegisteredCurrencysFeeBooks(env e, method f, DataTypes.Currency c,
    GenesisMath.Genesis g, uint256 thetaMin)
filtered {
    f -> f.selector == sig:registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256).selector
} {
    setupMetaVifiCurrencyGenesisUnzeroed(e);
    bytes32 registered = ghostMvCurrencyIdOne;

    mathint vaultFeesBefore = ghostMvCurrencyQU256[registered];
    mathint rentBookBefore = ghostMvCurrencyBU256[registered];

    registrationLaneAtTheGenesisId(f, e, c, g, thetaMin);

    assert(ghostMvCurrencyQU256[registered] == vaultFeesBefore && ghostMvCurrencyBU256[registered] == rentBookBefore,
        "a registration moves neither fee book of the currency registered before it");
}

// MV-VT-67: a registration mints FT and RT only to the core and burns no other holder's.
rule vtMvARegistrationMintsTheLegsToTheCoreOnly(env e, method f, DataTypes.Currency c, GenesisMath.Genesis g,
    uint256 thetaMin)
filtered {
    f -> f.selector == sig:registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256).selector
} {
    setupMetaVifiCurrencyGenesisUnzeroed(e);
    require(!ghostLegForeignMint && !ghostLegForeignBurn, "SCOPE: the leg records start clear");

    registrationLaneAtTheGenesisId(f, e, c, g, thetaMin);

    assert(!ghostLegForeignMint, "a registration mints a leg only to the core");
    assert(!ghostLegForeignBurn, "a registration burns no leg from another holder");
}
