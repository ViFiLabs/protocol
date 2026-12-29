// The parts of a real registration that the close never reads, pinned so that its example starts from real values.

import "VifiUSDC_LinkedMetaVifi_close_share_price_steps_definitions.spec";
import "../../MetaVifi/setup/core/MetaVifi_real_whole_start_no_factory_definitions.spec";

// The Issuer's seed, 13,954,500 fiat tokens beside as many of its own tokens.
function umPinTheStablePoolSeed() {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    address ft = ghostMvOneCurrencyFt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    // (config: config/ngn.config.toml currency.ssamm.amplification, currency.ssamm.commitment_lock)
    require(ghostSsCvlAmplification256[ssHook] == 1000 && ghostSsCvlCommitmentLock256[ssHook] == 604800,
        "SCOPE: the stable pool's amplification and its 7 day exit wait, as the config sets");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft && ghostMvOneCurrencySsammKeyCurrency1 == rwaFiat
        && ghostSsCvlReserve0128[ssHook] == 13954500000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 13954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 27909000000000000000000000 && ghostSsCvlTotalPending256[ssHook] == 0,
        "SCOPE: the ssAMM at the Issuer's genesis seed, the FT sorted first, both legs at par, no exit asked for");
    require(ghostERC20Balances128[ft][ssHook] == 13954500000000000000000000
        && ghostERC20Balances128[rwaFiat][ssHook] == 13954500000000,
        "SCOPE: the stable pool's hook holds the two legs of the seed, no more");
    // (config: config/ngn.config.toml currency.rwaFiat.decimals)
    require(ghostERC20Decimals8[rwaFiat] == 6, "SCOPE: the Issuer's own token has 6 decimals, as the config sets");
}

// An address that is none of the scene's tokens, hooks and contracts, and no precompile.
function umIsItsOwnAddress(address a) returns bool {
    return to_mathint(a) > 65535 && !DB_CORE_LIBRARY(a) && a != _MetaVifi.usdc() && a != _MetaVifi && a != _VifiUSDC
        && a != _MetaVifi.poolManager() && a != ghostMvOneCurrencyFt && a != ghostMvOneCurrencyRt
        && a != ghostMvOneCurrencyRwaFiat && a != ghostMvOneCurrencyVpammKeyHooks
        && a != ghostMvOneCurrencySsammKeyHooks && a != ghostMvOneCurrencyVarqKeyHooks
        && a != ghostMvOneCurrencyRateSource && a != ghostMvVenueOne && a != ghostMvVenueTwo;
}

// The vault's high-water mark, the vpAMM beside its pinned price, and no rent yet.
function umPinTheRestOfTheBooks() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostMvOneCurrencyVpammKeyCurrency0, ghostMvOneCurrencyVpammKeyCurrency1,
        require_uint24(ghostMvOneCurrencyVpammKeyFee24), require_int24(ghostMvOneCurrencyVpammKeyTickSpacing24),
        ghostMvOneCurrencyVpammKeyHooks);
    require(ghostPoolManagerTick[pm][pid] == 41966
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "SCOPE: the vpAMM's tick at the premium, the core's position its only liquidity");
    require(ghostMvOneRentPerShare256 == 0, "SCOPE: no rent accrued yet, as a registration leaves it");
    require(ghostVuHighWaterMark256 == 1000000000000000000,
        "SCOPE: the high-water mark at one dollar, as the first deposit sets it and no performance fee moves it");
}

// The Issuer's token, the USDC and the vault, each a contract of its own.
function umPinTheTokensApart() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    address rateSource = ghostMvOneCurrencyRateSource;
    address vpHook = ghostMvOneCurrencyVpammKeyHooks;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    address varqHook = ghostMvOneCurrencyVarqKeyHooks;
    require(to_mathint(rwaFiat) > 65535 && !DB_CORE_LIBRARY(rwaFiat) && rwaFiat != usdc && rwaFiat != pm
        && rwaFiat != _VifiUSDC && rwaFiat != vpHook && rwaFiat != ssHook && rwaFiat != varqHook
        && rwaFiat != rateSource,
        "SCOPE: the Issuer's own token is not the USDC, a hook, the rate source, the vault or the PoolManager");
    require(usdc != _VifiUSDC && usdc != vpHook && usdc != ssHook && usdc != varqHook,
        "SCOPE: the USDC is neither the vault nor a hook");
    require(_VifiUSDC != vpHook && _VifiUSDC != ssHook && _VifiUSDC != varqHook && _VifiUSDC != rateSource,
        "SCOPE: the vault is neither a hook nor the rate source");
}

// The keeper, the factory and the co-signer, each an address of its own.
function umPinTheCallers(env eCosign) {
    address keeper = ghostMvKeeper;
    address factory = ghostMvFactory;
    address cosigner = eCosign.msg.sender;
    require(umIsItsOwnAddress(keeper) && umIsItsOwnAddress(factory) && umIsItsOwnAddress(cosigner)
        && keeper != factory && keeper != cosigner && factory != cosigner,
        "SCOPE: the keeper, the factory and the co-signer are three addresses of their own");
    require(ghostSsCvlKeeper[ghostMvOneCurrencySsammKeyHooks] == keeper,
        "SCOPE: the stable pool's hook takes the core's own keeper");
}

// The close's start with those parts pinned too, and the close in a later block than the co-sign.
function setupCloseAfterThePricedEpochFromTheSeed(env eCosign, env eClose, bytes32 id) {
    setupCloseAfterThePricedEpoch(eCosign, eClose, id);
    require(eClose.block.number > eCosign.block.number, "SCOPE: the close, a second later, is in a later block");
    umPinTheStablePoolSeed();
    mvRealRecordedDepth(eCosign);
    umPinTheRestOfTheBooks();
    umPinTheTokensApart();
    umPinTheCallers(eCosign);
}

// What that start still leaves free, for the rule and its reach: every real fiat holder counted against the supply, no
// venue ever listed, nothing open with v4 or held back in the stable pool, the core's windows, and plain addresses.
function umPinTheWholeRealStart() {
    mvRealWholeStartNoFactory(false);
    mvRealStablePoolSettings();
    mvRealNothingOpenWithV4();
    mvRealContractsApart();
    require(mvRealIsAPlainAddress(_VifiUSDC), "SCOPE: the vault is no precompile and none of the core's libraries");
}
