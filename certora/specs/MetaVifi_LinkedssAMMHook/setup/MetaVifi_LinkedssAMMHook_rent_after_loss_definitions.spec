// NGN closed, and part of its Guarantors' rent written off by a venue's loss: the start of the second one's claim.

import "MetaVifi_LinkedssAMMHook_second_guarantor_definitions.spec";

// The fiat tokens the second Guarantor buys with 30,000 USDC, the currency's one purchase from the core.
definition MS_RENT_BUYER_FT() returns mathint = 41034638909181886414814215;

// The Guarantors' half of that purchase's fee, 30 dollars, 18 of them still in the book and 12 written off.
definition MS_RENT_LEFT() returns mathint = 18000000;
definition MS_RENT_WRITTEN_OFF() returns mathint = 12000000;

// The rent index that half leaves: 30 USDC in WAD over the two Guarantors' shares.
definition MS_RENT_INDEX() returns mathint = 1003040939594;

// The escrow the close keeps for the fiat tokens still out, at the rate it locked, rounded up.
definition MS_RENT_ESCROW() returns mathint = 40582509821;

// The closed currency as the factory registered it, but for the fee: governance gave the Guarantors half of it.
function msRentRegistration(env e) {
    require(ghostMvOneCurrencyTerminated, "SCOPE: the scene's one currency is closed");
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
    // (config: config/ngn.config.toml zk_oracle.genesis_rate, -, zk_oracle.tau_stale, -)
    require(ghostOgCvlRate256[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1329000000000000000000
        && ghostOgCvlAcceptedAt64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 1794873600
        && ghostOgCvlTauStale64[ghostMvOneCurrencyRateSource][ghostMvCurrencyIdOne] == 259200
        && e.block.timestamp == 1794877200,
        "SCOPE: the genesis rate of 1,329, accepted an hour before the call and still inside its window");
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcFloorZF128 == 0 && ghostMvOneOtcFloorZR128 == 0,
        "SCOPE: the OTC desk's limit and its floors never set, so no fill");
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "SCOPE: the vpAMM at the config's tick spacing, FT as currency1");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The dollar books. The venue lost 398,399.490179 dollars, the whole float of 398,387.490179 and 12 of the rent.
function msRentDollarBooks() {
    require(ghostMvOneCurrencySU256 == MS_RENT_ESCROW() && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0,
        "SCOPE: the escrow keeps the holders' claim, rounded up; the close empties the hub and the vault's fees");
    DataTypes.Currency c = _MetaVifi.currency(ghostMvCurrencyIdOne);
    require(ghostMvOneCurrencyBU256 == MS_RENT_LEFT() && to_mathint(c.bLossU) == MS_RENT_WRITTEN_OFF()
        && c.sLossU == 0,
        "SCOPE: the loss past the float cut 12 of the 30 USDC of rent and stopped short of the holders' claims");
    require(ghostMvAU256 == 0 && ghostMvTU256 == 1000000000 && ghostMvAResU256 == 0,
        "SCOPE: the loss took the whole float; the entry fees of the 400,000 USDC deposit stand, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi]
        == 1000000000 + MS_RENT_ESCROW() + MS_RENT_LEFT(),
        "SCOPE: the core's idle USDC is the entry fees, the escrow and the rent left, so no loss waits");
}

// The tokens after the close: the vpAMM pulled, the parked tokens burned, the rest still out. The raw units in the
// pool are v4's residue: a close leaves an empty ledger, so this is not a state the code produces.
function msRentTokens() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencyLockedD256 == 1354996010643208826434 && ghostMvOneCurrencyZF256 == 0
        && ghostMvOneCurrencyZR256 == 0,
        "SCOPE: the rate the close locks, 1,329 and the vpAMM's price after the purchase, and nothing parked");
    require(ghostMvOneCurrencyXR256 == 2 && ghostERC20TotalSupply256[rt] == 2 && ghostERC20Balances128[rt][pm] == 2
        && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: two raw redemption tokens in the pool, v4's residue; a close leaves none");
    require(ghostERC20TotalSupply256[ft] == MS_SEED_FT() + MS_RENT_BUYER_FT() + 22
        && ghostERC20Balances128[ft][pm] == MS_SECOND_RESERVE_FT() + 22 && ghostERC20Balances128[ft][_MetaVifi] == 0
        && ghostERC20Balances128[ft][ghostMsSecondGuarantor]
            == MS_BOUGHT_FIAT() - MS_SECOND_FT() + MS_RENT_BUYER_FT(),
        "SCOPE: fiat tokens of the stable pool, the second Guarantor and v4's 22 raw units of dust");
}

// v4's vpAMM after the close: the price the purchase left, four raw units of liquidity. The pin below keeps that dust.
function msRentVpamm() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = msExamplePoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 403954952341986701918866293598
        && ghostPoolManagerTick[pm][pid] == 32581 && ghostPoolManagerLiquidity128[pm][pid] == 4
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 4,
        "SCOPE: the vpAMM at the price the purchase left, the core's full-range position its only liquidity");
    require(ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyFt] == 0
        && ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyRt] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
    vpammPinDrainedLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 2, 22,
        79939999999999999978180, 2078121090818113585185781);
}

// The stable pool after the seed, a purchase with 4,000,000 cNGN and the second Guarantor's deposit.
function msRentStablePool(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    msExampleStablePoolSettings();
    require(ghostSsReserveZero128 == MS_SECOND_RESERVE_FT() && ghostSsReserveOne128 == MS_SECOND_RESERVE_RWA_FIAT(),
        "SCOPE: the two reserves after the purchase and the second Guarantor's deposit");
    require(ghostERC20Balances128[rwaFiat][pm] == MS_SECOND_RESERVE_RWA_FIAT(),
        "SCOPE: the PoolManager holds the stable pool's rwaFiat");
    require(ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(ft))] == MS_SECOND_RESERVE_FT()
        && ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(rwaFiat))]
            == MS_SECOND_RESERVE_RWA_FIAT(),
        "SCOPE: the hook's claims in the PoolManager are the stable pool's two reserves");
    require(_MetaVifi.genesisDOfView(e, ghostMvCurrencyIdOne) == require_uint256(MS_SEED_DEPTH()),
        "SCOPE: the depth recorded at the seed is the seed's own");
}

// The two Guarantors' shares and the rent they earned: both came before the purchase that paid it.
function msRentShares() {
    address second = ghostMsSecondGuarantor;
    address issuer = ghostMvOneCurrencyIssuer;
    require(ghostSsShares256[0] == 1000 && ghostSsShares256[issuer] == MS_SEED_DEPTH() - 1000
        && ghostSsShares256[second] == MS_SECOND_SHARES()
        && ghostSsTotalShares256 == MS_SEED_DEPTH() + MS_SECOND_SHARES(),
        "SCOPE: the seed's shares, the Issuer's but the locked minimum, beside the second Guarantor's");
    require(forall address other. other != 0 && other != issuer && other != second => ghostSsShares256[other] == 0,
        "SCOPE: nobody else holds shares");
    require(ghostSsTotalPending256 == 0 && ghostSsPendingShares256[issuer] == 0
        && ghostSsPendingShares256[second] == 0 && ghostSsUnlockAt256[issuer] == 0
        && ghostSsUnlockAt256[second] == 0 && ghostSsEscrowTotalZero128 == 0 && ghostSsEscrowTotalOne128 == 0,
        "SCOPE: nobody ever asked to withdraw, so nothing is held back");
    require(to_mathint(ghostMvOneRentPerShare256) == MS_RENT_INDEX() && ghostSsRentDebtOf256[issuer] == 0
        && ghostSsRentPendingOf256[issuer] == 0 && ghostSsRentDebtOf256[second] == 0
        && ghostSsRentPendingOf256[second] == 0,
        "SCOPE: one purchase's rent on the index, both Guarantors in before it, and none of it claimed");
}

// The rest of the record: the close's co-sign, no pause, no breach, no defence, and the lost venue off the list.
function msRentNothingElseHappened(env e) {
    dbOneCurrencyClockState(e);
    require(ghostMvOneCosignedAtOf256 == 1794614400,
        "SCOPE: the close was co-signed three days before the hour of the call, and the date stays on record");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no defend window and no defend spend");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    // The one venue ever listed read zero after its loss; the Curator closed it and took it off the list.
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed any more");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues' rows empty: a delisting deletes the row and its watermark");
    msExampleNoVenueOnTheList();
    require(ghostMvAycExemptionSpent, "SCOPE: the lost venue's listing spent the first listing's exemption");
    require(_MetaVifi.pendingLossSinceView(e) == 0, "SCOPE: no loss waits for a raise");
}

// The two people: the Issuer, and the second Guarantor, which made both purchases and claims for itself.
function msRentHolders(env e) {
    address second = ghostMsSecondGuarantor;
    address issuer = ghostMvOneCurrencyIssuer;
    require(msExampleIsAUser(second) && msExampleIsAUser(issuer) && issuer != second,
        "SCOPE: the Issuer and the second Guarantor are two users of their own");
    require(e.msg.sender == second, "SCOPE: the second Guarantor calls; anyone may, and the holder named is paid");
    msExampleHolders(second);
    require(ERC20_ACCOUNT_BOUNDS(_MetaVifi.usdc(), second),
        "SCOPE: the second Guarantor is one of the five holders of USDC");
    msExampleNoStrangersRows();
}

// The whole start, once the raise has written the rent down and the lost venue is off the list.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsRentAfterLossStart(env e) {
    msRentRegistration(e);
    msRentDollarBooks();
    msRentTokens();
    msRentVpamm();
    msRentStablePool(e);
    msRentShares();
    msExampleTheHookOwesNothing();
    msRentNothingElseHappened(e);
    msExampleDeploymentLimits(e);
    msRentHolders(e);
    msEveryContractApart();
}

// The venues' value the loss check adds up over the core's list, which is empty here.
function msRentNoVenueLeft() returns uint256 {
    require(ghostMvAycVenuesLength == 0, "SCOPE: no venue listed any more");
    return 0;
}

// The holder of the claim.
function msRentTheSecondClaims(address holder) {
    require(holder == ghostMsSecondGuarantor, "SCOPE: the claim is for the second Guarantor's rent");
}
