// The contraction example's NGN at two other moments: before the Issuer's seed, and seven days after an exit request.

import "MetaVifi_LinkedssAMMHook_contraction_example_definitions.spec";

// The Issuer's seed, 13,954,500 on each leg, and the pool's depth right after it.
definition MS_SEED_FT() returns mathint = 13954500000000000000000000;
definition MS_SEED_RWA_FIAT() returns mathint = 13954500000000;
definition MS_SEED_DEPTH() returns mathint = 27909000000000000000000000;

// The shares the Issuer asks to withdraw, half of the pool, and the second its commitment lock ends.
definition MS_ASKED_SHARES() returns mathint = 13954500000000000000000000;
definition MS_ASKED_UNLOCK() returns mathint = 1794877200;

// The caller of every Guarantor function of the core, inside the lock it opens at the PoolManager.
function msExampleTheKeeperCalls(env e) {
    address keeper = ghostMvKeeper;
    setupMetaVifiLinkedssAMMHookInSwap();
    require(e.msg.sender == keeper, "SCOPE: the keeper calls, the one caller the core's Guarantor functions admit");
    require(to_mathint(keeper) > 65535 && !DB_CORE_LIBRARY(keeper) && keeper != _MetaVifi && keeper != _ssAMMHook
        && keeper != _HelperCVL && keeper != _MetaVifi.usdc() && keeper != _MetaVifi.poolManager()
        && keeper != ghostMvOneCurrencyFt && keeper != ghostMvOneCurrencyRt && keeper != ghostMvOneCurrencyRwaFiat
        && keeper != ghostMvOneCurrencyVpammKeyHooks && keeper != ghostMvOneCurrencyVarqKeyHooks
        && keeper != ghostMvOneCurrencyRateSource && keeper != ghostMvVenueOne && keeper != ghostMvVenueTwo
        && keeper != ghostMvFactory && keeper != ghostMvVault,
        "SCOPE: the keeper is a contract of its own");
}

// The hook owes the PoolManager nothing on either leg, as every earlier call leaves it.
function msExampleTheHookOwesNothing() {
    address pm = _MetaVifi.poolManager();
    require(ghostPoolManagerCurrencyDelta[pm][_ssAMMHook][ghostMvOneCurrencyFt] == 0
        && ghostPoolManagerCurrencyDelta[pm][_ssAMMHook][ghostMvOneCurrencyRwaFiat] == 0,
        "SCOPE: the hook owes the PoolManager nothing and is owed nothing, as every earlier call leaves it");
}

// The two facts of the stable pool that no call changes, and no allowance from the core to its hook.
function msExampleStablePoolSettings() {
    address ft = ghostMvOneCurrencyFt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    // (config: config/ngn.config.toml currency.ssamm.amplification)
    require(_ssAMMHook.amplification() == 1000, "SCOPE: the stable pool's amplification, as the config sets");
    // (config: config/ngn.config.toml currency.rwaFiat.decimals)
    require(ghostERC20Decimals8[rwaFiat] == 6, "SCOPE: the Issuer's own token has 6 decimals, as the config sets");
    require(ghostMvOneCurrencySsammKeyCurrency0 == ft && ghostSsWadScaleZero64 == 1
        && ghostSsWadScaleOne64 == 1000000000000, "SCOPE: the FT sorted first, each leg at its own scale");
    require(ghostERC20Allowances256[ft][_MetaVifi][_ssAMMHook] == 0
        && ghostERC20Allowances256[rwaFiat][_MetaVifi][_ssAMMHook] == 0,
        "SCOPE: no allowance from the core to the hook");
}

// --- just before the Issuer's seed ---

// The core's books and tokens as registration leaves them: the contraction example's, with the seed still in the core.
function msSeedExampleBooks() {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rt = ghostMvOneCurrencyRt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    require(ghostERC20TotalSupply256[ft] == 66450000000000000000000000
        && ghostERC20TotalSupply256[rt] == 50000000000000000000000,
        "SCOPE: the supplies the genesis set mints, a supply ratio of 1329");
    require(ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyXR256 == 49999999999999999978180
        && ghostMvOneCurrencyZF256 == MS_PARKED_FIAT() && ghostMvOneCurrencyZR256 == 21820,
        "SCOPE: the escrow, the pooled redemption tokens and the parked books a registration leaves");
    require(ghostERC20Balances128[ft][_MetaVifi] == MS_PARKED_FIAT() + MS_SEED_FT()
        && ghostERC20Balances128[rwaFiat][_MetaVifi] == MS_SEED_RWA_FIAT(),
        "SCOPE: the core holds the parked tokens and both legs of the seed, minted to it and pulled from the Issuer");
    require(ghostERC20Balances128[ft][pm] == MS_MANAGER_FIAT() - MS_STABLE_POOL_FIAT()
        && ghostERC20Balances128[rwaFiat][pm] == 0,
        "SCOPE: the PoolManager holds the vpAMM's fiat leg, and nothing for the stable pool yet");
    require(ghostERC20Balances128[rt][_MetaVifi] == 21820 && ghostERC20Balances128[rt][pm] == 49999999999999999978180,
        "SCOPE: the core holds the parked redemption tokens, the PoolManager the vpAMM's");
    require(MS_HOLDER_HOLDS_NONE(rt, 0, _MetaVifi, pm) && MS_HOLDER_HOLDS_NONE(rt, 1, _MetaVifi, pm)
        && MS_HOLDER_HOLDS_NONE(rt, 2, _MetaVifi, pm) && MS_HOLDER_HOLDS_NONE(rt, 3, _MetaVifi, pm)
        && MS_HOLDER_HOLDS_NONE(rt, 4, _MetaVifi, pm),
        "SCOPE: no holder of the redemption token but the core and the PoolManager, as registration mints it");
    require(ghostMvAU256 == 907500000000 && ghostMvTU256 == 2500000000 && ghostMvAResU256 == 0,
        "SCOPE: the vault float a deposit of 1,000,000 USDC and the registration leave, nothing reserved");
    require(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 1010000000000,
        "SCOPE: the core's idle USDC is the sum of its books");
}

// The stable pool as the factory opens it, before any deposit.
function msSeedExampleEmptyPool(env e, address issuer) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    msExampleStablePoolSettings();
    require(ghostSsReserveZero128 == 0 && ghostSsReserveOne128 == 0 && ghostSsTotalShares256 == 0
        && ghostSsShares256[0] == 0 && ghostSsShares256[issuer] == 0 && ghostSsTotalPending256 == 0
        && ghostSsPendingShares256[issuer] == 0 && ghostSsUnlockAt256[issuer] == 0,
        "SCOPE: no reserves and no shares yet, so nobody has asked to withdraw any");
    require(ghostSsEscrowTotalZero128 == 0 && ghostSsEscrowTotalOne128 == 0, "SCOPE: nothing held back from an exit");
    require(ghostMvOneRentPerShare256 == 0 && ghostSsRentDebtOf256[issuer] == 0
        && ghostSsRentPendingOf256[issuer] == 0, "SCOPE: no rent accrued yet");
    require(ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(ft))] == 0
        && ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(rwaFiat))] == 0,
        "SCOPE: the hook has no claims in the PoolManager yet");
    require(_MetaVifi.genesisDOf(e, ghostMvCurrencyIdOne) == 0, "SCOPE: no depth recorded before the seed");
    require(to_mathint(readDSsAMMMathCVL(require_uint256(MS_SEED_FT()),
        require_uint256(MS_SEED_RWA_FIAT() * 1000000000000), 1000)) == MS_SEED_DEPTH(),
        "SAFE: the seed's depth, by the pool's own formula the sum of its two equal legs");
}

// The whole start: the opening of the currency, after its registration and before its last step, the seed.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsSeedExampleStart(env e, address issuer) {
    msExampleRegistration(e);
    msExampleHolders(issuer);
    msSeedExampleBooks();
    msExampleVpamm();
    msSeedExampleEmptyPool(e, issuer);
    msExampleNoStrangersRows();
    msExampleTheHookOwesNothing();
    msExampleNothingElseHappened(e);
    msExampleDeploymentLimits(e);
    msExampleTheKeeperCalls(e);
    require(msExampleIsAUser(issuer), "SCOPE: the Issuer is a user of its own");
}

// --- seven days after an exit request ---

// The contraction example's stable pool after the Issuer asked to withdraw half of its shares.
function msPayoutExampleStablePool(env e, address issuer) {
    address pm = _MetaVifi.poolManager();
    address ft = ghostMvOneCurrencyFt;
    address rwaFiat = ghostMvOneCurrencyRwaFiat;
    msExampleStablePoolSettings();
    require(ghostSsReserveZero128 == MS_STABLE_POOL_FIAT() && ghostSsReserveOne128 == 17954500000000,
        "SCOPE: the two reserves after the purchase at the code's own quote; a request moves none");
    require(ghostSsTotalPending256 == MS_ASKED_SHARES() && ghostSsPendingShares256[issuer] == MS_ASKED_SHARES(),
        "SCOPE: the Issuer alone has asked to withdraw, for half of the pool");
    require(ghostSsTotalShares256 == MS_SEED_DEPTH() - MS_ASKED_SHARES() && ghostSsShares256[0] == 1000
        && ghostSsShares256[issuer] == MS_SEED_DEPTH() - MS_ASKED_SHARES() - 1000,
        "SCOPE: the other half still active, the Issuer's but the locked minimum");
    require(ghostSsUnlockAt256[issuer] == MS_ASKED_UNLOCK(),
        "SCOPE: asked for seven days before the call, so the lock has just ended");
    require(ghostSsEscrowTotalZero128 == 0 && ghostSsEscrowTotalOne128 == 0 && ghostSsEscrowZeroOf256[issuer] == 0
        && ghostSsEscrowOneOf256[issuer] == 0, "SCOPE: nothing held back from an earlier exit");
    require(ghostMvOneRentPerShare256 == 0 && ghostSsRentDebtOf256[issuer] == 0
        && ghostSsRentPendingOf256[issuer] == 0,
        "SCOPE: no rent accrued, since the vault takes the whole fee");
    require(ghostERC20Balances128[ft][pm] == MS_MANAGER_FIAT()
        && ghostERC20Balances128[rwaFiat][pm] == 17954500000000,
        "SCOPE: the PoolManager holds the vpAMM's fiat leg and the stable pool's two reserves");
    require(ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(ft))] == MS_STABLE_POOL_FIAT()
        && ghostERC6909Balances128[pm][_ssAMMHook][require_uint256(to_mathint(rwaFiat))] == 17954500000000,
        "SCOPE: the hook's claims in the PoolManager are the stable pool's two reserves");
    require(_MetaVifi.genesisDOf(e, ghostMvCurrencyIdOne) == require_uint256(MS_SEED_DEPTH()),
        "SCOPE: the depth recorded at the seed is the seed's own");
    require(to_mathint(readDSsAMMMathCVL(4977562068546849653599762, 8977250000000000000000000, 1000))
        == MS_SEED_DEPTH() - MS_ASKED_SHARES(),
        "SAFE: the depth of the half the payout leaves, by the pool's own formula to the last digit");
}

// The whole start. The currency is over seven days old: its registration used an earlier acceptance of the rate of
// 1,329, and the gate has taken the same rate again an hour before the call.
// UNSAFE: start worked out by hand; no run plays the steps before it
function setupMsPayoutExampleStart(env e, address issuer, address buyer) {
    msExampleRegistration(e);
    msExampleHolders(buyer);
    msExampleBooks();
    msExampleVpamm();
    msPayoutExampleStablePool(e, issuer);
    msExampleNoStrangersRows();
    msExampleTheHookOwesNothing();
    msExampleNothingElseHappened(e);
    msExampleDeploymentLimits(e);
    msEveryContractApart();
    msExampleTheKeeperCalls(e);
    require(msExampleIsAUser(buyer) && msExampleIsAUser(issuer) && issuer != buyer,
        "SCOPE: the Issuer and the buyer of the purchase are two users of their own");
    require(ghostERC20Balances128[ghostMvOneCurrencyFt][buyer] == MS_BOUGHT_FIAT(),
        "SCOPE: the buyer holds the fiat tokens the purchase gave it, all there are outside the pools");
}
