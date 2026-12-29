// The one start of the cut claim's point rules: one closed currency whose escrow a venue's loss cut, and one holder.

import "../currency/MetaVifi_currency_single_cut_books.spec";
import "../core/MetaVifi_real_registration_definitions.spec";

methods {
    function MetaVifiHarness.pauseMax() external returns (uint256) envfree;
    function MetaVifiHarness.rrMax() external returns (uint256) envfree;
}

// The fiat tokens the holder claims with, 1,000 USDC at the locked rate.
definition MV_CUT_CLAIM_FIAT() returns uint256 = 1395450000000000000000000;

// What the loss left in the holders' escrow, 4,000 USDC, and what it cut from it, 6,000 USDC and one raw unit.
definition MV_CUT_CLAIM_ESCROW() returns mathint = 4000000000;
definition MV_CUT_CLAIM_ESCROW_LOST() returns mathint = 6000000001;

// The books after 400,000 USDC of deposits, one currency registered and closed, and a venue that lost all of the
// 405,000 USDC it held: the mark took the whole float, the raise cut the escrow, and the venue was delisted.
function mvCutClaimBooks(bytes32 id) {
    require(ghostMvCurrencyIdsLength == 1 && id == ghostMvCurrencyIdOne && ghostMvOneCurrencyTerminated,
        "SCOPE: the one registered currency, closed");
    require(ghostMvAU256 == 0 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: no float left, the manager's fees, which no loss takes, and nothing reserved");
    require(ghostMvOneCurrencySU256 == MV_CUT_CLAIM_ESCROW() && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow after the cut, and the other dollar books empty");
    require(ghostMvOneCurrencySLossU256 == MV_CUT_CLAIM_ESCROW_LOST() && ghostMvOneCurrencyBLossU256 == 0,
        "SCOPE: the part of the claims the loss cut; there was no rent to cut");
    require(ghostMvOneCurrencyLockedD256 == 1395449999999999999999 && ghostMvOneCurrencyZF256 == 0
        && ghostMvOneCurrencyZR256 == 0, "SCOPE: the rate the close locks, and nothing parked");
    require(ghostMvOneCurrencyXR256 == 2 && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 2,
        "SCOPE: the two raw redemption tokens the close's rounded pull leaves in the pool");
    require(!ghostMvOneCurrencyFtIsCurrency0,
        "SCOPE: the fiat token is the pool's currency1, the order this locked rate comes from");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 5000000000,
        "SCOPE: the core's idle USDC, 5,000, is the fees and what is left of the escrow");
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed any more");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
}

// One holder outside the protocol, with the fiat tokens of the claim and no USDC.
function mvCutClaimHolder(address holder) {
    address ft = ghostMvOneCurrencyFt;
    address usdc = _MetaVifi.usdc();
    require(holder != _MetaVifi && holder != _MetaVifi.poolManager() && holder != ft
        && holder != ghostMvOneCurrencyRt && holder != usdc, "SCOPE: a holder outside the protocol");
    require(ghostERC20TotalSupply256[ft] == 13954500000000000000000058,
        "SCOPE: the fiat supply the close leaves, the dust its rounded pull keeps in the pool included");
    require(ghostERC20Balances128[ft][holder] == MV_CUT_CLAIM_FIAT() && ghostERC20Balances128[usdc][holder] == 0,
        "SCOPE: the holder has the fiat tokens of the claim and no USDC");
}

// The pools after the close pulled the core's liquidity and the holder took a tenth of the Issuer's seed out.
function mvCutClaimPools() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    mvRealVpammAt(645843177804368339026270910302, 41966, 7);
    mvRealVpammDrainedAtGenesisPrice(58);
    require(ghostERC20Balances128[ft][pm] == 58 && ghostERC20Balances128[rt][pm] == 2
        && ghostERC20Balances128[ft][_MetaVifi] == 0 && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: the raw units the close leaves in the pool, and none of either token with the core");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft
        && ghostSsCvlReserve0128[ssHook] == 12559050000000000000000000 && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 12559050000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 25118100000000000000000000,
        "SCOPE: the stable pool with nine tenths of the Issuer's seed, the FT sorted first, both legs at par");
}

// What the registration and the deployment set, which neither the loss nor the close changed.
function mvCutClaimRegistration(env e) {
    mvRealPoolKeys();
    mvRealStablePoolSettings();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealNoRent();
    mvRealClocksNeverStarted(e);
    mvRealNothingOpenWithV4();
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    // (config: config.toml fees.max_gamma)
    require(ghostViFiFactoryMaxGamma == 50000000000000000,
        "SCOPE: the factory's ceiling on a currency's fee at the deployment's config");
    require(ghostMvOneCosignedAtOf256 >= 1794873600 && ghostMvOneCosignedAtOf256 <= to_mathint(e.block.timestamp),
        "SCOPE: the close was co-signed after the registration, and the date stays on record");
}

// The core's scene at that start, the holder calling.
function setupMvCutClaimPoint(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvCutClaimBooks(id);
    mvCutClaimHolder(e.msg.sender);
    mvCutClaimPools();
    mvCutClaimRegistration(e);
    mvRealHolder(e.msg.sender);
}
