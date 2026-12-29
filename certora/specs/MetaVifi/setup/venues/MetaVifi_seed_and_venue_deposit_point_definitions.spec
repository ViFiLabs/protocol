// The Issuer's seed of the stable pool at its registration, and a venue deposit two days later. Each has its one start.

import "MetaVifi_one_venue_point_definitions.spec";
import "MetaVifi_venues_write_down_trusted_read_raise_stand_in_definitions.spec";

// The first stand-in, _AycVenueA elsewhere: a hook here cannot use an alias of a file the prover reads later.
using AycVenueStandIn as _AycVenueSeedA;

// --- the value of the currency's pool position and parked books, which both starts share ---

// What WaterfallLib._marks gives at the start's price, supplies and books, each division floored as in the code.
function mvGenesisMarks(uint256 position, uint256 parked) {
    require(position == 4761904761904761903689 && parked == 35238095238095238096302,
        "SAFE: the vpAMM position and the parked books at the code's own value for this start");
}

// --- the Issuer's seed ---

// One leg of the seed in WAD, and the depth of its two equal legs.
definition MV_SEED_LEG() returns mathint = 13954500000000000000000000;
definition MV_SEED_DEPTH() returns mathint = 27909000000000000000000000;

// The currency inside its registration's transaction: registered, both seed legs on the core, the stable pool empty.
function mvSeedCurrency(env e) {
    require(e.block.timestamp == 1794873600, "SCOPE: the seed comes in the registration's own block");
    require(ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated,
        "SCOPE: the start has one registered currency, not closed");
    mvRealPoolKeys();
    mvRealVpammAtGenesis();
    mvRealNothingOpenWithV4();
    mvRealGenesisRate(e);
    mvRealCurrencySettings();
    mvRealFiatHolders();
    mvRealStablePoolSettings();
    mvRealNoRent();
    mvRealClocksNeverStarted(e);
    require(ghostMvOneCosignedAtOf256 == 0, "SCOPE: governance co-signed no termination");
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise");
    mvRealContractsApart();
    mvRealRoles();
    mvRealDeploymentLimits(e);
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
}

// The stable pool as the factory opens it, before its first deposit, and no depth recorded yet.
function mvSeedEmptyPool(env e) {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    require(ghostSsCvlTotalShares256[ssHook] == 0 && ghostSsCvlReserve0128[ssHook] == 0
        && ghostSsCvlReserve1128[ssHook] == 0, "SCOPE: a stable pool with no shares and no reserves");
    mvRealStablePoolClaims();
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlWadScale064[ssHook] == 1 && ghostSsCvlWadScale164[ssHook] == 1000000000000,
        "SCOPE: the FT sorted first in the stable pool, its legs of 18 and 6 decimals");
    require(_MetaVifi.genesisDOfView(e, ghostMvCurrencyIdOne) == 0, "SCOPE: no depth recorded before the seed");
    require(to_mathint(readDSsAMMMathCVL(require_uint256(MV_SEED_LEG()), require_uint256(MV_SEED_LEG()), 1000))
        == MV_SEED_DEPTH(),
        "SAFE: the depth of two equal legs is their sum at any amplification, by the pool's own formula");
}

// The books near genesis, v4's rounding kept, the seed still on the core.
function mvSeedBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "UNSAFE: the supplies the genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0
        && ghostMvOneCurrencyXR256 == 49999999999999999978180
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the escrow a registration leaves; the pooled and parked books with v4's rounding kept");
    require(ghostERC20Balances128[ft][_MetaVifi] == 49173000000000000000000004 + MV_SEED_LEG()
        && ghostERC20Balances128[rt][_MetaVifi] == 21820
        && ghostERC20Balances128[ft][pm] == 3322499999999999999999996
        && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the core holds the parked tokens and the seed's FT, the PoolManager the vpAMM's two legs");
    require(MV_HELD_ONLY_BY(rt, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ERC20_ACCOUNT_BOUNDS(ghostMvOneCurrencyRwaFiat, _MetaVifi)
        && ghostERC20Balances128[ghostMvOneCurrencyRwaFiat][_MetaVifi] == 13954500000000,
        "SCOPE: the core holds the seed's other leg, just pulled from the Issuer");
    require(ghostMvAU256 == 309000000000 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0
        && ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 410000000000,
        "SCOPE: 400,000 USDC of deposits and the Issuer's stake, all of it idle, nothing reserved");
    require(ghostMvAycVenuesLength == 0 && !ghostMvAycListed[_AycVenueA] && !ghostMvAycListed[_AycVenueB],
        "SCOPE: no venue listed yet");
    require(mvRealIsAPlainAddress(_AycVenueA) && mvRealIsAPlainAddress(_AycVenueB),
        "SCOPE: neither stand-in is a precompile or one of the core's libraries");
}

// The seed the keeper hands on: the Issuer's two equal legs. The first deposit mints the depth less the locked shares.
function mvSeedDeposit(address owner, mathint amount0, mathint amount1, mathint minted) {
    mvRealHolder(owner);
    require(owner == ghostMvOneCurrencyIssuer, "SCOPE: the keeper names the Issuer as the seed's owner");
    require(amount0 == MV_SEED_LEG() && amount1 == 13954500000000,
        "SCOPE: the seed's two legs, 13,954,500 FT and as many of the Issuer's own token");
    require(minted == MV_SEED_DEPTH() - SS_CVL_MINIMUM_LIQUIDITY(),
        "SAFE: a first deposit's shares by the hook's own formula, the depth less the locked shares");
}

// --- the venue deposit ---

// The books after 400,000 USDC of deposits, the registration and a first venue deposit of 100,000 USDC.
function mvVenueDepositBooks() {
    require(ghostMvAU256 == 309000000000 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: a float of 309,000 USDC and 1,000 USDC of entry fees, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 310000000000
        && ghostERC20Balances128[_MetaVifi.usdc()][_AycVenueA] == 100000000000,
        "SCOPE: 310,000 USDC idle in the core, and 100,000 held by the stand-in it was put into");
    require(ghostMvAycMarked256[_AycVenueA] == 100000000000, "SCOPE: the venue marked at the 100,000 USDC put in");
    require(!ghostMvAycListed[_AycVenueB], "SCOPE: the second stand-in is not listed, so the call names the first");
}

// The venue around a deposit of 50,000 USDC, which raises its value by exactly that much.
function mvVenueDepositVenue(env e) {
    // (config: config.toml ayc.exposure_cap)
    require(ghostMvAycParamsExposureCap256[_AycVenueA] == 500000000000,
        "SCOPE: a cap of 500,000 USDC, as the config sets");
    uint256 s = _AycVenueA.stateCount();
    mvOneVenueAnswers(e, s, 100000000000, 100000000000);
    require(!_AycVenueA.refusesDepositAt(s), "SCOPE: the venue takes the deposit");
    uint256 next = require_uint256(s + 1);
    require(!_AycVenueA.refusesValuationAt(next) && _AycVenueA.valuationAt(next) == 150000000000,
        "SCOPE: after the deposit the venue's value is up by the 50,000 USDC put in");
}

// The caller is a plain holder whom governance lets deploy idle USDC at once.
function mvVenueDepositCaller(env e) {
    mvRealHolder(e.msg.sender);
    require(VIFI_GOVERNANCE_ALLOWS(e.msg.sender, _MetaVifi, to_bytes4(sig:deployIdle(address, uint256).selector)),
        "SCOPE: governance lets the caller deploy idle USDC with no delay");
}

// The amount is the call's own argument, so it is bound where the stand-in records the deposit, its one write.
hook Sstore _AycVenueSeedA.lastDeposited uint256 deposited {
    require(deposited == 50000000000, "SCOPE: the call deposits 50,000 USDC");
}

// --- the two starts ---

// The keeper alone may seed the stable pool, and here only a plain holder deploys idle USDC, so the caller names the
// start.
function mvSeedOrVenueDepositStart(env e) {
    address governance = _MetaVifi.i_governance;
    require(mvRealIsItsOwnAddress(governance) && governance != e.msg.sender && governance != ghostMvKeeper
        && governance != ghostMvFactory && governance != ghostMvVault,
        "SCOPE: the governance is a contract of its own, neither the caller nor one of the core's three roles");
    if (e.msg.sender == ghostMvKeeper) {
        mvSeedCurrency(e);
        mvSeedEmptyPool(e);
        mvSeedBooks();
    } else {
        mvOneVenueCurrency(e);
        mvOneVenueAsListed(e);
        mvVenueDepositBooks();
        mvVenueDepositVenue(e);
        mvVenueDepositCaller(e);
    }
}
