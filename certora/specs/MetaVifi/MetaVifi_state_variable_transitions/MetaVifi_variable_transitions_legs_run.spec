// Who the token legs mint to and burn from, and the fee books. Own file: its two leg stand-ins record their targets.

// TRUSTED: conf cuts setFactory, setKeeper, setVault from every property
import "MetaVifi_variable_transitions_baseline_run.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// The variable transitions runner with the two leg summaries recording their targets: the legs' mint and burn
// records, written only by the two overrides below.
persistent ghost bool ghostLegForeignMint;
persistent ghost bool ghostLegForeignBurn;
persistent ghost address ghostLegLastBurnFrom;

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
    ghostLegLastBurnFrom = from;
}

// MV-VT-16: swaps aside, FT/RT mint only to the core, and burn only from it or claimants.
// SCOPE: baseline only, the mark cut and the pool's removal, mint and push models writing nothing
// UNSAFE: swaps, registration and the write-down are not checked
rule vtMvLegsMintToAndBurnFromTheCoreOnly(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);
    require(!ghostLegForeignMint && !ghostLegForeignBurn, "SCOPE: the leg records start clear");

    f(e, args);

    assert(!ghostLegForeignMint, "outside the swap doors the core mints a leg only to itself");
    assert(ghostLegForeignBurn
        => f.selector == sig:claimFiat(bytes32, uint256).selector && ghostLegLastBurnFrom == e.msg.sender,
        "it burns a leg from another holder only in a fiat claim, and then from the claim's caller");
}

// MV-VT-17: swaps aside, neither a currency's vault fee book nor its rent book ever rises.
// SCOPE: baseline only, the mark cut and the pool's removal, mint and push models writing nothing
// UNSAFE: registration and the write-down are not checked; we lose a break in them
rule vtMvFeeBooksRiseOnlyInASwap(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    f(e, args);

    assert(ghostMvOneCurrencyQU256 <= vaultFeesBefore, "outside the swap doors the vault's fee book never rises");
    assert(ghostMvOneCurrencyBU256 <= rentBookBefore, "outside the swap doors the rent book never rises");
}

// MV-HL-168: a fiat claim moves no FT or USDC of a holder other than its caller.
// NOTE: Other holders: every FT and USDC holder but the protocol and its venue stand-ins.
// UNSAFE: the protocol and its venues are not counted as holders
rule hlMvClaimFiatBurnsAndPaysOnlyTheCaller(env e, bytes32 id, uint256 fiatAmount, address other) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(!AYC_VENUE_STAND_IN(e.msg.sender), "SCOPE: a caller outside the venue stand-ins");
    require(other != e.msg.sender && other != _MetaVifi && !AYC_VENUE_STAND_IN(other),
        "SCOPE: another holder, outside the core and its venue stand-ins");
    address ft = ghostMvOneCurrencyFt;
    address usdc = _MetaVifi.usdc();
    mathint otherFiatBefore = ghostERC20Balances128[ft][other];
    mathint otherUsdcBefore = ghostERC20Balances128[usdc][other];

    _MetaVifi.claimFiat(e, id, fiatAmount);

    assert(ghostERC20Balances128[ft][other] == otherFiatBefore && ghostERC20Balances128[usdc][other] == otherUsdcBefore,
        "a fiat claim moves no other holder's fiat tokens or USDC");
}

// MV-HL-168a: a fiat claim burns the FT it names from its caller.
rule hlMvClaimFiatBurnsTheCallersFiat(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(!AYC_VENUE_STAND_IN(e.msg.sender), "SCOPE: a caller outside the venue stand-ins");
    address ft = ghostMvOneCurrencyFt;
    mathint callerFiatBefore = ghostERC20Balances128[ft][e.msg.sender];

    _MetaVifi.claimFiat(e, id, fiatAmount);

    assert(ghostERC20Balances128[ft][e.msg.sender] == callerFiatBefore - fiatAmount,
        "a fiat claim burns its amount of the caller's fiat tokens");
}

// MV-HL-168b: a fiat claim pays the USDC it returns to its caller.
rule hlMvClaimFiatPaysTheCaller(env e, bytes32 id, uint256 fiatAmount) {
    SETUP_MV(e, e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(!AYC_VENUE_STAND_IN(e.msg.sender), "SCOPE: a caller outside the venue stand-ins");
    address usdc = _MetaVifi.usdc();
    mathint callerUsdcBefore = ghostERC20Balances128[usdc][e.msg.sender];

    uint256 usdcOut = _MetaVifi.claimFiat(e, id, fiatAmount);

    assert(ghostERC20Balances128[usdc][e.msg.sender] == callerUsdcBefore + usdcOut,
        "a fiat claim pays its USDC to the caller");
}
