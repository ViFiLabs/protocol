// A second Guarantor in the contraction example's pool: its deposit, its payout, and its claim after a close.

import "MetaVifi_LinkedssAMMHook_guarantor_examples_definitions.spec";

// The buyer of the example's purchase, which deposits 1,000,000 of its fiat tokens and 1,000,000 of the rwaFiat.
// SAFE: free; each start below makes it a user of its own
persistent ghost address ghostMsSecondGuarantor;

definition MS_SECOND_FT() returns mathint = 1000000000000000000000000;
definition MS_SECOND_RWA_FIAT() returns mathint = 1000000000000;

// The shares that deposit mints, and the pool's two reserves and depth after it.
definition MS_SECOND_SHARES() returns mathint = 2000048390500713752630719;
definition MS_SECOND_RESERVE_FT() returns mathint = 10955124137093699307199523;
definition MS_SECOND_RESERVE_RWA_FIAT() returns mathint = 18954500000000;
definition MS_SECOND_DEPTH() returns mathint = 29909048390500713752630719;

// The slice of both reserves those shares are worth, before anyone trades again.
definition MS_SECOND_SLICE_FT() returns mathint = 732580258390593378736585;
definition MS_SECOND_SLICE_RWA_FIAT() returns mathint = 1267506632868;

// The second Guarantor, the Issuer and the locked row are the pool's only holders, and only the second Guarantor may
// have asked to withdraw.
function msSecondHolders(mathint active, mathint pending) {
    address second = ghostMsSecondGuarantor;
    address issuer = ghostMvOneCurrencyIssuer;
    require(msExampleIsAUser(second) && msExampleIsAUser(issuer) && issuer != second,
        "SCOPE: the Issuer and the second Guarantor are two users of their own");
    msExampleHolders(second);
    msExampleNoStrangersRows();
    require(ghostSsShares256[0] == 1000 && ghostSsShares256[issuer] == MS_SEED_DEPTH() - 1000
        && ghostSsShares256[second] == active && ghostSsTotalShares256 == MS_SEED_DEPTH() + active,
        "SCOPE: the seed's shares, the Issuer's but the locked minimum, beside the second Guarantor's");
    require(ghostSsPendingShares256[second] == pending && ghostSsTotalPending256 == pending
        && ghostSsUnlockAt256[issuer] == 0
        && (forall address other. other != second => ghostSsPendingShares256[other] == 0),
        "SCOPE: nobody else has asked to withdraw");
    require(forall address other. other != 0 && other != issuer && other != second => ghostSsShares256[other] == 0,
        "SCOPE: nobody else holds shares");
    require(ghostSsEscrowTotalZero128 == 0 && ghostSsEscrowTotalOne128 == 0 && ghostSsEscrowZeroOf256[second] == 0
        && ghostSsEscrowOneOf256[second] == 0, "SCOPE: nothing held back from an earlier exit");
    require(ghostMvOneRentPerShare256 == 0 && ghostSsRentDebtOf256[second] == 0
        && ghostSsRentPendingOf256[second] == 0 && ghostSsRentDebtOf256[issuer] == 0
        && ghostSsRentPendingOf256[issuer] == 0,
        "SCOPE: no rent accrued, since the vault takes the whole fee");
}

// The two reserves after the second Guarantor's deposit, and the hook's claims, which are those two reserves.
function msSecondReserves(env e) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    msExampleStablePoolSettings();
    require(ghostSsReserveZero128 == MS_SECOND_RESERVE_FT() && ghostSsReserveOne128 == MS_SECOND_RESERVE_RWA_FIAT(),
        "SCOPE: the two reserves after the purchase and the second Guarantor's deposit");
    require(ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(ft))] == MS_SECOND_RESERVE_FT()
        && ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(rwaFiat))]
            == MS_SECOND_RESERVE_RWA_FIAT(),
        "SCOPE: the hook's claims in the PoolManager are the stable pool's two reserves");
    require(ghostERC20Balances128[rwaFiat][pm] == MS_SECOND_RESERVE_RWA_FIAT(),
        "SCOPE: the PoolManager holds the stable pool's rwaFiat");
    require(ghostERC20Balances128[ft][ghostMsSecondGuarantor] == MS_BOUGHT_FIAT() - MS_SECOND_FT(),
        "SCOPE: the second Guarantor holds the fiat tokens it did not deposit, all there are outside the pools");
    require(_MetaVifi.genesisDOf(e, ghostMvCurrencyIdOne) == require_uint256(MS_SEED_DEPTH()),
        "SCOPE: the depth recorded at the seed is the seed's own");
}

// --- the deposit ---

// The contraction example's books, with the two legs of the deposit already in the core, where the keeper pulls them.
// The pooled and parked figures keep v4's rounding and are not the code's.
function msSecondDepositBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "SCOPE: the supplies the genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyXR256 == 49999999999999999978180
        && ghostMvOneCurrencyZF256 == MS_PARKED_FIAT() && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the escrow a registration leaves; the pooled and parked books with v4's rounding kept");
    require(ghostERC20Balances128[ft][_MetaVifi] == MS_PARKED_FIAT() + MS_SECOND_FT()
        && ghostERC20Balances128[ghostMvOneCurrencyRwaFiat][_MetaVifi] == MS_SECOND_RWA_FIAT(),
        "SCOPE: the core holds the parked tokens and both legs of the deposit, which the keeper has just pulled");
    require(ghostERC20Balances128[rt][_MetaVifi] == 21820 && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the core holds the parked redemption tokens, the PoolManager the vpAMM's");
    require(ghostMvAU256 == 907500000000 && ghostMvTU256 == 2500000000 && ghostMvAResU256 == 0,
        "SCOPE: the vault float a deposit of 1,000,000 USDC and the registration leave, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1010000000000,
        "SCOPE: the core's idle USDC is the sum of its books");
}

// The pool's depth before and after the deposit, as the deposit solves it and as theta reads it.
function msSecondDepositDepths() {
    uint256 ft = require_uint256(MS_STABLE_POOL_FIAT());
    uint256 ftAfter = require_uint256(MS_SECOND_RESERVE_FT());
    require(to_mathint(dSsAMMMathCVL(ft, 17954500000000000000000000, 1000)) == MS_SEED_DEPTH()
        && to_mathint(dSsAMMMathCVL(ftAfter, 18954500000000000000000000, 1000)) == MS_SECOND_DEPTH()
        && to_mathint(readDSsAMMMathCVL(ftAfter, 18954500000000000000000000, 1000)) == MS_SECOND_DEPTH(),
        "SAFE: the depth on both sides of the deposit, by the pool's own formula to the last digit");
}

// The whole start of the deposit, right after the purchase.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsSecondDepositStart(env e) {
    msExampleRegistration(e);
    msSecondDepositBooks();
    msExampleVpamm();
    msExampleStablePool(e, ghostMvOneCurrencyIssuer);
    msSecondHolders(0, 0);
    msSecondDepositDepths();
    require(ghostSsUnlockAt256[ghostMsSecondGuarantor] == 0, "SCOPE: the second Guarantor never asked to withdraw");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][ghostMsSecondGuarantor] == MS_BOUGHT_FIAT() - MS_SECOND_FT(),
        "SCOPE: the second Guarantor keeps the other fiat tokens the purchase gave it");
    msExampleTheHookOwesNothing();
    msExampleNothingElseHappened(e);
    msExampleDeploymentLimits(e);
    msEveryContractApart();
    msExampleTheKeeperCalls(e);
}

// --- the payout ---

// The whole start of the payout. The currency is over seven days old: its registration used an earlier acceptance of
// the rate of 1,329, and the gate has taken the same rate again an hour before the call.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsSecondPayoutStart(env e) {
    msExampleRegistration(e);
    msExampleBooks();
    msExampleVpamm();
    msSecondReserves(e);
    msSecondHolders(0, MS_SECOND_SHARES());
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][_MetaVifi.poolManager()] == MS_MANAGER_FIAT() + MS_SECOND_FT(),
        "SCOPE: the PoolManager holds the vpAMM's fiat leg and the stable pool's");
    require(ghostSsUnlockAt256[ghostMsSecondGuarantor] == MS_ASKED_UNLOCK(),
        "SCOPE: asked for seven days before the call, so the lock has just ended");
    require(to_mathint(readDSsAMMMathCVL(10222543878703105928462938, 17686993367132000000000000, 1000))
        == 27909000000000539709410321,
        "SAFE: the depth the payout leaves, by the pool's own formula to the last digit");
    msExampleTheHookOwesNothing();
    msExampleNothingElseHappened(e);
    msExampleDeploymentLimits(e);
    msEveryContractApart();
    msExampleTheKeeperCalls(e);
}

// --- the claim after the close ---

// The closed currency as the factory registered it: the contraction example's settings, which a close leaves alone.
function msClosedRegistration(env e) {
    require(ghostMvOneCurrencyTerminated, "SCOPE: the scene's one currency is closed");
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(ghostMvOneCurrencyGamma256 == 2000000000000000 && ghostMvOneCurrencyAlphaBps256 == 10000,
        "SCOPE: the swap fee of 0.2%, all of it to the vault, as the config sets");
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
    require(ghostMvOneOtcPremiumLimit128 == 0 && ghostMvOneOtcPRev128 == 0 && ghostMvOneOtcFloorZF128 == 0
        && ghostMvOneOtcFloorZR128 == 0, "SCOPE: the OTC desk and its floors never set");
    dbOneCurrencyRegistration(_MetaVifi.usdc(), _MetaVifi.poolManager());
    dbHookFlags(ghostMvOneCurrencyVpammKeyHooks, DB_VPAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencySsammKeyHooks, DB_SSAMM_HOOK_FLAGS());
    dbHookFlags(ghostMvOneCurrencyVarqKeyHooks, DB_VARQ_HOOK_FLAGS());
    // (config: config/ngn.config.toml currency.vpamm.tick_spacing)
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 == 60 && !ghostMvOneCurrencyFtIsCurrency0,
        "SCOPE: the vpAMM at the config's tick spacing, FT as currency1");
    require(ghostMvAdapter == 0, "SCOPE: no deprecated adapter");
}

// The books and tokens after the close: the vpAMM pulled, the parked tokens burned, the holders' claim in escrow.
// The raw units in the pool are v4's residue: a close leaves an empty ledger.
function msClosedBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    require(ghostMvOneCurrencySU256 == 10000000001 && ghostMvOneCurrencyHU256 == 0 && ghostMvOneCurrencyQU256 == 0
        && ghostMvOneCurrencyBU256 == 0,
        "SCOPE: the escrow keeps the holders' claim, rounded up, and the other dollar books are empty");
    DataTypes.Currency c = _MetaVifi.currency(ghostMvCurrencyIdOne);
    require(c.sLossU == 0 && c.bLossU == 0,
        "SCOPE: no loss was ever cut from the claims or the rent");
    require(ghostMvOneCurrencyLockedD256 == 1395449999999999999999 && ghostMvOneCurrencyZF256 == 0
        && ghostMvOneCurrencyZR256 == 0, "SCOPE: the rate the close locks, and nothing parked");
    require(ghostMvOneCurrencyXR256 == 2 && ghostERC20TotalSupply256[rt] == 2 && ghostERC20Balances128[rt][pm] == 2
        && ghostERC20Balances128[rt][_MetaVifi] == 0,
        "SCOPE: two raw redemption tokens in the pool, v4's residue; a close leaves none");
    require(ghostERC20TotalSupply256[ft] == 13954500000000000000000058
        && ghostERC20Balances128[ft][pm] == MS_SECOND_RESERVE_FT() + 58 && ghostERC20Balances128[ft][_MetaVifi] == 0,
        "SCOPE: the PoolManager holds the stable pool's fiat tokens and v4's 58 raw units of dust");
    require(ghostMvAU256 == 997499999999 && ghostMvTU256 == 2500000000 && ghostMvAResU256 == 0,
        "SCOPE: the float with what the close released to the vault, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1010000000000,
        "SCOPE: the core's idle USDC is the float, the fees and the escrow");
}

// v4's vpAMM after the close: price unmoved, seven raw units of liquidity. The ledger pin below keeps that dust.
function msClosedVpamm() {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = msExamplePoolId();
    bytes32 position = ghostPoolManagerPositionKey(_MetaVifi, -887220, 887220, to_bytes32(0));
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 645843177804368339026270910302
        && ghostPoolManagerTick[pm][pid] == 41966 && ghostPoolManagerLiquidity128[pm][pid] == 7
        && ghostPoolManagerPositionLiquidity128[pm][pid][position] == 7,
        "SCOPE: the vpAMM at one price, the core's full-range position its only liquidity");
    require(ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyFt] == 0
        && ghostPoolManagerCurrencyDelta[pm][_MetaVifi][ghostMvOneCurrencyRt] == 0,
        "SCOPE: the core owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
    vpammPinDrainedLedgerCVL(ghostMvOneCurrencyVpammKeyHooks, pid, 2, 58,
        49999999999999999978180, 3322499999999999999999996);
}

// No pause, no breach, no defence, no venue: the co-sign that let the Curator close the currency is all on record.
function msClosedNothingElseHappened(env e) {
    dbOneCurrencyClockState(e);
    require(ghostMvOneCosignedAtOf256 == 1794873600,
        "SCOPE: the close was co-signed an hour before the call, and the date stays on record");
    require(ghostMvPausedUntil256 == 0 && ghostMvPausedUntilOfZero256 == 0 && ghostMvOnePausedUntilOf256 == 0,
        "SCOPE: no pause ever set");
    require(ghostMvOneDefendWindowStartOf256 == 0 && ghostMvOneDefendSpentOf256 == 0,
        "SCOPE: no defend window and no defend spend");
    require(!ghostMvOneThetaClockBelow && ghostMvOneThetaClockBreachedAt40 == 0 && ghostMvOneThetaClockSince40 == 0
        && ghostMvOneThetaClockHeldSince40 == 0 && ghostMvOneThetaClockBelowFor40 == 0
        && ghostMvOneThetaClockPausedFor40 == 0 && ghostMvOneThetaClockPauseStartedAt40 == 0,
        "SCOPE: the theta clock empty, as registration leaves it");
    require(ghostMvAycVenuesLength == 0, "UNSAFE: no venue listed, as the Base deployment's approved list is empty");
    require(!ghostMvAycListed[ghostMvVenueOne] && !ghostMvAycListed[ghostMvVenueTwo]
        && !ghostMvAycClosed[ghostMvVenueOne] && !ghostMvAycClosed[ghostMvVenueTwo]
        && ghostMvAycMarked256[ghostMvVenueOne] == 0 && ghostMvAycMarked256[ghostMvVenueTwo] == 0,
        "SCOPE: the two pinned venues' rows empty, neither ever listed");
    msExampleNoVenueEver();
}

// The whole start of the claim, within the hour after the Curator closed the currency.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsSecondClosureStart(env e) {
    msClosedRegistration(e);
    msClosedBooks();
    msClosedVpamm();
    msSecondReserves(e);
    msSecondHolders(MS_SECOND_SHARES(), 0);
    require(ghostSsUnlockAt256[ghostMsSecondGuarantor] == 0, "SCOPE: the second Guarantor never asked to withdraw");
    msExampleTheHookOwesNothing();
    msClosedNothingElseHappened(e);
    msExampleDeploymentLimits(e);
    msEveryContractApart();
    msExampleTheKeeperCalls(e);
}
