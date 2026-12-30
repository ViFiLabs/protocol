// NGN closed, and part of its Guarantors' rent written off by a venue's loss: the core's start of a rent claim.

import "../currency/MetaVifi_currency_single_cut_books.spec";
import "../core/MetaVifi_admitted_start_definitions.spec";
import "../core/MetaVifi_real_registration_definitions.spec";
import "../core/MetaVifi_real_unread_limits_definitions.spec";

// The second Guarantor, which bought fiat tokens from the core, deposited some of them and calls for its rent.
persistent ghost address ghostMvRentSecondGuarantor;

// ==================== Definitions ====================

// The stable pool's fiat reserve and the fiat tokens the second Guarantor holds, two parts of the supply.
definition MV_RENT_POOL_FT() returns mathint = 10955124137093699307199523;
definition MV_RENT_SECOND_FT() returns mathint = 44034014772088187107614692;

// The escrow the close keeps for the fiat tokens still out, at the rate it locked, rounded up.
definition MV_RENT_ESCROW() returns mathint = 40582509821;

// The dollar books. A venue's loss took the whole float and 12 of the 30 USDC of rent, and stopped short of the claims.
function mvRentDollarBooks() {
    require(ghostMvCurrencyIdsLength == 1 && ghostMvOneCurrencyTerminated,
        "UNSAFE: only a core with one registered currency, closed, is checked");
    require(ghostMvOneCurrencySU256 == MV_RENT_ESCROW() && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0,
        "SCOPE: the escrow keeps the holders' claim, rounded up; the close empties the hub and the vault's fees");
    require(ghostMvOneCurrencyBU256 == 18000000 && ghostMvOneCurrencyBLossU256 == 12000000
        && ghostMvOneCurrencySLossU256 == 0,
        "SCOPE: the loss past the float cut 12 of the 30 USDC of rent and nothing of the holders' claims");
    require(ghostMvAU256 == 0 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: the loss took the whole float; the entry fees of the 400,000 USDC deposit stand, nothing reserved");
    require(ERC20_ACCOUNT_BOUNDS(_MetaVifi.usdc(), _MetaVifi)
        && ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1000000000 + MV_RENT_ESCROW() + 18000000,
        "SCOPE: the core, one of the USDC's five holders, has the entry fees, the escrow and the rent left");
}

// The tokens after the close: the vpAMM pulled, the parked tokens burned, the rest still out. The raw units in the
// pool are v4's residue: a close leaves an empty ledger, so this is not a state the code produces.
function mvRentTokens() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencyLockedD256 == 1354996010643208826434 && ghostMvOneCurrencyZF256 == 0
        && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: the rate the close locks, 1,329 and the vpAMM's price after the purchase, and nothing parked");
    require(ERC20_ACCOUNT_BOUNDS(rt, _MetaVifi) && ERC20_ACCOUNT_BOUNDS(rt, pm)
        && ghostMvOneCurrencyXR256 == 2 && ghostERC20TotalSupply256[rt] == 2 && ghostERC20Balances128[rt][pm] == 2
        && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: two raw redemption tokens in the pool, v4's residue; a close leaves none");
    mvRealFiatHolders();
    require(ERC20_ACCOUNT_BOUNDS(ft, ghostMvRentSecondGuarantor)
        && ghostERC20TotalSupply256[ft] == MV_RENT_POOL_FT() + MV_RENT_SECOND_FT() + 22
        && ghostERC20Balances128[ft][ghostMvRentSecondGuarantor] == MV_RENT_SECOND_FT()
        && ghostERC20Balances128[ft][pm] == 22 && ghostERC20Balances128[ft][_MetaVifi] == 0,
        "SCOPE: fiat tokens of the stable pool, the second Guarantor and v4's 22 raw units of dust");
    mvRealVpammAt(403954952341986701918866293598, 32581, 4);
    vpammPinDrainedLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, mvRealVpammPid(), 2, 22,
        79939999999999999978180, 2078121090818113585185781);
}

// The stable pool after the seed, a purchase with 4,000,000 cNGN and the second Guarantor's deposit.
function mvRentStablePool(env e) {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    mvRealStablePoolSettings();
    mvRealStablePoolClaims();
    mvRealRecordedDepth(e);
    require(ghostMvOneCurrencySsammKeyCurrency0 == ghostMvOneCurrencyFt
        && ghostSsCvlReserve0128[ssHook] == MV_RENT_POOL_FT() && ghostSsCvlWadScale064[ssHook] == 1
        && ghostSsCvlReserve1128[ssHook] == 18954500000000 && ghostSsCvlWadScale164[ssHook] == 1000000000000
        && ghostSsCvlTotalShares256[ssHook] == 29909048390500713752630719,
        "SCOPE: the two reserves and the shares after the purchase and the second Guarantor's deposit");
}

// The rent of one purchase, 30 USDC by the two Guarantors' shares: both came before it, and none of it is claimed.
function mvRentOwed() {
    address ssHook = ghostMvOneCurrencySsammKeyHooks;
    address second = ghostMvRentSecondGuarantor;
    address issuer = ghostMvOneCurrencyIssuer;
    require(ghostSsCvlShares256[ssHook][0] == 1000 && ghostSsCvlShares256[ssHook][issuer] == 27908999999999999999999000
        && ghostSsCvlShares256[ssHook][second] == 2000048390500713752630719,
        "SCOPE: the seed's shares, the Issuer's but the locked minimum, beside the second Guarantor's");
    require(forall address other. other != 0 && other != issuer && other != second
        => ghostSsCvlShares256[ssHook][other] == 0, "SCOPE: nobody else holds shares");
    require(ghostMvOneRentPerShare256 == 1003040939594,
        "SCOPE: the rent index 30 USDC leaves over the shares of the two Guarantors");
    require(ghostSsCvlRentOwed256[ssHook][second] == 2006130 && ghostSsCvlRentOwed256[ssHook][issuer] == 27993869,
        "SCOPE: the rent each Guarantor's shares earned at that index, rounded down");
    require(forall address other. other != second && other != issuer => ghostSsCvlRentOwed256[ssHook][other] == 0,
        "SCOPE: no rent for anyone else: that of the 1,000 locked shares rounds to 0");
}

// The closed currency as the factory registered it, but for the fee: governance gave the Guarantors half of it.
function mvRentRegistration(env e) {
    // (config: config/ngn.config.toml currency.fee.gamma)
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 5000,
        "SCOPE: the config's swap fee of 0.2%, and half of it to the vault, since governance cut the config's whole");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.genesis.buffer, currency.theta_min)
    require(ghostMvOneCurrencyProvision256 == 100000000000 && ghostMvOneCurrencyBuffer256 == 500000000000000000
        && ghostMvOneThetaMinOf256 == 100000000000000000,
        "SCOPE: the provision, the half of it held as headroom, and the theta floor, as the config sets");
    // (config: config/ngn.config.toml currency.8453.premium, zk_oracle.genesis_rate)
    require(ghostMvOneCurrencyPremium256 == 66450000000000000000
        && ghostMvOneCurrencyGenesisOr256 == 1329000000000000000000,
        "SCOPE: the vpAMM's opening premium of 66.45 and the genesis rate of 1,329, as the config sets");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0 && ghostMvOneOtcFloorZF128 == 0
        && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the OTC desk's limit and its floors never set, so no fill");
    require(e.block.timestamp == 1794877200,
        "SCOPE: the call three days and an hour after the close was co-signed");
    mvRealGenesisRate(e);
    mvRealPoolKeys();
}

// The rest of the record: the close's co-sign, no pause, no breach, no defence, and the lost venue off the list.
function mvRentNothingElseHappened(env e) {
    mvRealClocksNeverStarted(e);
    mvRealNothingOpenWithV4();
    require(ghostMvOneCosignedAtOf256 == 1794614400,
        "SCOPE: the close was co-signed three days before the hour of the call, and the date stays on record");
    // The one venue ever listed read zero after its loss; the Curator closed it and took it off the list.
    require(ghostMvAycVenuesLength == 0, "UNSAFE: only a core with no venue listed is checked");
    require(ghostMvAycVenuesElements[0] == 0 && ghostMvAycVenuesElements[1] == 0 && ghostMvAycExemptionSpent,
        "SCOPE: the lost venue's slot cleared, and the first listing's exemption spent on it");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycParamsExposureCap256[ghostMvVenueOne] == 0 && ghostMvAycParamsExposureCap256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxGainBps256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxGainBps256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsMaxAge256[ghostMvVenueOne] == 0 && ghostMvAycParamsMaxAge256[ghostMvVenueTwo] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueOne] == 0
        && ghostMvAycParamsFreezeWindow256[ghostMvVenueTwo] == 0
        && ghostMvAycSilentSince256[ghostMvVenueOne] == 0 && ghostMvAycSilentSince256[ghostMvVenueTwo] == 0
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues' rows empty: a delisting deletes the row and its watermark");
    require(ghostMvAycCapRaisedAt256[ghostMvVenueOne] == 1794528000 && ghostMvAycCapRaisedAt256[ghostMvVenueTwo] == 0,
        "SCOPE: the lost venue listed a day before the co-sign, a time its delisting keeps; the other never listed");
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise");
}

// Every contract and person at an address of its own. Anyone may claim for a holder; here the second Guarantor does.
function mvRentAddresses(env e) {
    mvRealContractsApart();
    mvRealCoreOffPrecompiles();
    mvRealRoles();
    mvRealHolder(ghostMvOneCurrencyIssuer);
    mvRealHolder(ghostMvRentSecondGuarantor);
    require(ghostMvOneCurrencyIssuer != ghostMvRentSecondGuarantor,
        "SCOPE: the Issuer and the second Guarantor are two users of their own");
    require(e.msg.sender == ghostMvRentSecondGuarantor && e.msg.value == 0, "SCOPE: the second Guarantor calls");
}

// The whole start after the raise and the delisting, its figures worked out by hand: no run plays the steps before it.
// The admitted start's invariants are left out: the figures meet every one. The first four calls are its other lines.
function setupMvRentClaimAfterLossStart(env e) {
    requireMvStartListingBounds();
    requireMvStartVpammKeyAsBuilt();
    requireMvStartUsdcAsWired();
    requireMvStartStandInCounters();
    mvRentDollarBooks();
    mvRentTokens();
    mvRentStablePool(e);
    mvRentOwed();
    mvRentRegistration(e);
    mvRentNothingElseHappened(e);
    mvRentAddresses(e);
    mvRealDeploymentLimits(e);
    mvRealUnreadLimits();
}
