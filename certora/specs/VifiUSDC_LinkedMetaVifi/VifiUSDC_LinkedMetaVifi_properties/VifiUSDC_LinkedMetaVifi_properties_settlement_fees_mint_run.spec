// Entry file for a deposit or a mint that pays epoch 1 in full and books the waiting fee. Own file: that start.

import "VifiUSDC_LinkedMetaVifi_properties_settlement_fees.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_hub_start_definitions.spec";
import "../../hooks/ssAMMHook/setup/ssAMMHook_cvl.spec";

// What buying back all of NGN's circulating fiat costs at the start, in USDC units: 9,884.033679 (ExitMath.optimalR).
definition UM_HUB_EXIT_COST() returns mathint = 9884033679;

// AycLib.value adds up the listed venues, and the start below lists none.
override function libWaterfallVenueValueKeyedCVL() returns uint256 {
    return 0;
}

// NGN's worth at exit is its books less that cost; a mint moves neither the books nor the pools the cost is read from.
override function libNavRowKeyedCVL(bytes32 id, bool atExitValue) returns mathint {
    uint128 position;
    uint128 parked;
    if (atExitValue) {
        mathint assets = ghostMvCurrencySU256[id] + ghostMvCurrencyHU256[id] + ghostMvCurrencyQU256[id];
        return assets > UM_HUB_EXIT_COST() ? (assets - UM_HUB_EXIT_COST()) * USDC_TO_WAD_MV_CVL() : 0;
    }
    return (ghostMvCurrencyQU256[id] + ghostMvCurrencyHU256[id] + libHeadroomKeyedCVL(id)) * USDC_TO_WAD_MV_CVL()
        + position + parked;
}

// The core's cash after the hub is emptied, and a new minter with one dollar.
function umPinTheCashAndTheMinter(env e) {
    address usdc = _MetaVifi.usdc();
    address minter = e.msg.sender;
    require(ghostMvAU256 == 907500000000 && ghostMvAResU256 == UM_HUB_SET_ASIDE() && ghostMvTU256 == 2500000000,
        "SCOPE: the float is the deposit less its fee and NGN's draw of 90,000 USDC, the entry fee is in the purse");
    // The float, the purse and NGN's escrow: every booked dollar is idle, so no loss is read.
    require(ghostERC20Balances128[usdc][_MetaVifi] == 1010000000000 && ghostERC20Balances128[usdc][_VifiUSDC] == 0,
        "SCOPE: the core holds the deposit and the Issuer's 10,000 USDC idle, the vault none");
    // The token model has five holders, their balances adding up to its supply.
    require(ghostErc20AccountsValues[usdc][0] == _MetaVifi && ghostErc20AccountsValues[usdc][1] == _VifiUSDC
        && ghostErc20AccountsValues[usdc][2] == minter && ghostERC20Balances128[usdc][minter] == 1000000
        && ghostERC20Balances128[usdc][ghostErc20AccountsValues[usdc][3]] == 0
        && ghostERC20Balances128[usdc][ghostErc20AccountsValues[usdc][4]] == 0,
        "SCOPE: a new user holds one dollar, and no other holder has any USDC");
    require(ghostERC20Allowances256[usdc][minter][_VifiUSDC] == 1000000,
        "SCOPE: the minter allows the vault that dollar");
}

// What the vault asks before it prices a mint: the keeper's mark, and whether NGN is about to be closed. Theta is one
// at this pool, ten times its floor: the seed is all the pool ever took.
function umPinTheChecksBeforeAMint(bytes32 id) {
    address stablePool = ghostMvCurrencySsammKeyHooks[id];
    require(!ghostVifiKeeperMarkRefuses[0], "SCOPE: the keeper's mark goes through");
    // (config: config/ngn.config.toml currency.ssamm.amplification)
    require(ghostSsCvlAmplification256[stablePool] == 1000,
        "SCOPE: the stable pool's amplification, as the config sets");
    require(ghostMvCurrencySsammKeyCurrency0[id] == ghostMvCurrencyFt[id]
        && ghostSsCvlReserve0128[stablePool] == 13954500000000000000000000 && ghostSsCvlWadScale064[stablePool] == 1
        && ghostSsCvlReserve1128[stablePool] == 13954500000000 && ghostSsCvlWadScale164[stablePool] == 1000000000000,
        "SCOPE: the stable pool holds the Issuer's seed, 13,954,500 a side, the fiat token sorted first");
    // (config: config.toml termination.grace_window)
    require(_MetaVifi.i_graceWindow == 604800, "SCOPE: the core's grace window of 7 days, as the config sets");
}

// Epoch 1 priced while NGN's hub held most of the float, the hub emptied, no funding call yet, and a new minter.
function umPinTheHubStartBeforeAMint(env e) {
    bytes32 id = ghostMvCurrencyIdOne;
    require(ghostMvCurrencyIdOne != ghostMvCurrencyIdTwo && ghostMvCurrencyIdsLength == 1
        && ghostMvCurrencyIdsElements[0] == id, "SCOPE: NGN is the one registered currency");
    umPinTheHubStartSettings(e);
    umPinTheOtherCurrencyUnregistered(ghostMvCurrencyIdTwo);
    umPinNgnAsRegistered(id);
    umPinNgnUntouched(id);
    umPinNgnBooks(e, id);
    umPinEpochOnePricedOverTheHub(e);
    umPinTheCashAndTheMinter(e);
    umPinTheChecksBeforeAMint(id);
    umPinTheHubStartAddresses(e, id);
}

// The scene's valid-state setup word for word, then the start above.
override function setupVifiUSDCLinkedMetaVifiValidState(env e) {
    setupVifiUSDCLinkedMetaVifi(e);
    requireVifiUSDCLinkedMetaVifiInvariants(e);
    umPinTheHubStartBeforeAMint(e);
}

// NOTE: The two rules as written, over the setup above; properties_settlement_fees.conf takes them from any start.
// NOTE: A deposit passes the same checks as a mint and pays the core the same way, so the start serves both.
use rule hlUmDepositBooksFeesOnlyOnceTheSettlementEpochIsFunded;
use rule hlUmMintBooksFeesOnlyOnceTheSettlementEpochIsFunded;
