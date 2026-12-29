// The one start of the sweep after a close: one closed currency, and fiat tokens sent to the stable pool's hook.

import "../currency/MetaVifi_currency_single_cut_books.spec";
import "../core/MetaVifi_real_registration_definitions.spec";
import "../core/MetaVifi_real_unread_limits_definitions.spec";

// The fiat tokens the Issuer sent to the hook without a trade, worth 1,000 USDC at the locked rate.
definition MV_SWEEP_GIFT_FIAT() returns mathint = 1395450000000000000000000;

// The books: 400,000 USDC deposited at the 0.25% entry fee, one currency registered with 100,000 USDC, 90,000 of it
// from the float, and closed with nothing traded against the vault.
function mvSweepPointBooks() {
    require(ghostMvCurrencyIdsLength == 1 && ghostMvOneCurrencyTerminated,
        "UNSAFE: only a core with one registered currency, closed, is checked");
    require(ghostMvAU256 == 398999999999 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: the float and the manager's fees the close leaves, nothing reserved");
    require(ghostMvOneCurrencySU256 == 10000000001 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow keeps the holders' claim, rounded up, and the other dollar books are empty");
    require(ghostMvOneCurrencySLossU256 == 0 && ghostMvOneCurrencyBLossU256 == 0,
        "SCOPE: no loss was ever cut from the claims or the rent");
    require(ghostMvOneCurrencyLockedD256 == 1395449999999999999999 && ghostMvOneCurrencyZF256 == 0
        && ghostMvOneCurrencyZR256 == 0, "SCOPE: the rate the close locks, and nothing parked");
    require(ghostMvOneCurrencyXR256 == 2 && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 2,
        "SCOPE: the two raw redemption tokens the close's rounded pull leaves in the pool");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 410000000000,
        "SCOPE: the core's idle USDC is the float, the fees and the escrow");
    require(ghostMvAycVenuesLength == 0, "UNSAFE: only a core with no venue listed is checked");
}

// The pools after the close pulled the core's liquidity, the Issuer took a tenth of its seed out of the stable pool,
// and sent the fiat tokens of it to the hook. The hook's balance stands for its claims in the PoolManager.
function mvSweepPointPools() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    mvRealFiatHolders();
    require(ERC20_ACCOUNT_BOUNDS(rt, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(rt, pm)
        && ERC20_ACCOUNT_BOUNDS(_MetaVifi.usdc(), _MetaVifi),
        "SCOPE: the core and the PoolManager among the redemption token's five holders, the core among the USDC's");
    mvRealVpammAt(645843177804368339026270910302, 41966, 7);
    mvRealVpammDrainedAtGenesisPrice(58);
    require(ghostERC20TotalSupply256[ft] == 13954500000000000000000058,
        "SCOPE: the fiat supply the close leaves, the dust its rounded pull keeps in the pool included");
    require(ghostERC20Balances128[ft][pm] == 58 && ghostERC20Balances128[rt][pm] == 2
        && ghostERC20Balances128[ft][_MetaVifi] == 0 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: the raw units the close leaves in the pool, and none of either token with the core");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft
        && ghostSsCvlReserve0128[ssHook] == 12559050000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 12559050000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 25118100000000000000000000,
        "SCOPE: the stable pool with nine tenths of the Issuer's seed, the FT sorted first, both legs at par");
    require(ghostERC20Balances128[ft][ssHook] == ghostSsCvlReserve0128[ssHook] + MV_SWEEP_GIFT_FIAT()
        && ghostERC20Balances128[ghostMvOneCurrencySsammKeyCurrency1][ssHook] == ghostSsCvlReserve1128[ssHook],
        "SCOPE: the hook has the pool's two reserves and the fiat tokens it was sent, which its book does not count");
}

// What the registration and the deployment set, which the close did not change.
function mvSweepPointRegistration(env e) {
    mvRealPoolKeys();
    mvRealStablePoolSettings();
    mvRealRecordedDepth(e);
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealNoRent();
    mvRealClocksNeverStarted(e);
    mvRealNothingOpenWithV4();
    mvRealContractsApart();
    mvRealRoles();
    // The Issuer signs its registration, which no library and no precompile can.
    mvRealHolder(ghostMvOneCurrencyIssuer);
    mvRealDeploymentLimits(e);
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
    require(ghostMvOneCosignedAtOf256 >= 1794873600 && ghostMvOneCosignedAtOf256 <= to_mathint(e.block.timestamp),
        "SCOPE: the close was co-signed after the registration, and the date stays on record");
    require(e.block.timestamp >= 1795478400,
        "SCOPE: at least the 7 day exit wait after the registration, since the Issuer's tenth has left the pool");
}

// The start of the one sweep. Anyone may ask the keeper for it, and the core takes it from the keeper alone.
function mvSweepPoint(env e) {
    mvSweepPointBooks();
    mvSweepPointPools();
    mvSweepPointRegistration(e);
    require(e.msg.sender == ghostMvKeeper && e.msg.value == 0, "SCOPE: the core's keeper calls");
}
