// The peso pool after its genesis and two equal deposits by one Guarantor, who then asks to withdraw every share.

import "../ssAMMHook_invariants/ssAMMHook_valid_state.spec";
import "ssAMMHook_solo.spec";
import "ssAMMHook_admitted_start_definitions.spec";

// The scene's contracts, which the hook's start refuses as its PoolManager or a leg.
definition SS_START_SCENE_CONTRACT(address a) returns bool = a == _ssAMMHook || a == _HelperCVL;

// The genesis seeds 16,000,000 whole tokens of each leg: a tenth of 100,000 USDC at 1,540 + 60 pesos to the dollar.
// By config/ars.config.toml: currency.genesis.provision, zk_oracle.genesis_rate and currency.84532.premium.
definition SS_POINT_SEED() returns mathint = 16000000 * 10^18;

// Each deposit: 1,000,000 whole fiat tokens and 10^38 raw of the rwaFiat, which has 18 decimals.
definition SS_POINT_FIAT_DEPOSIT() returns mathint = 1000000 * 10^18;
definition SS_POINT_RWA_DEPOSIT() returns mathint = 10^38;

// The reserves after the two deposits, the fiat token as the first leg.
definition SS_POINT_FIAT_RESERVE() returns mathint = SS_POINT_SEED() + 2 * SS_POINT_FIAT_DEPOSIT();
definition SS_POINT_RWA_RESERVE() returns mathint = SS_POINT_SEED() + 2 * SS_POINT_RWA_DEPOSIT();

// The shares the hook's curve mints at amplification 1,000: the Issuer's for the seed, the Guarantor's for the rest.
definition SS_POINT_ISSUER_SHARES() returns mathint = 2 * SS_POINT_SEED() - MINIMUM_LIQUIDITY_SS_CVL();
definition SS_POINT_OWNER_SHARES() returns mathint = 225763655471116019949041092444155048;

// The largest payout of one leg the hook can make, type(int128).max.
definition SS_POINT_MAX_PAYOUT() returns mathint = 2^127 - 1;

// An ordinary account or contract: no precompile, no contract of the scene, no part of the hook's wiring.
function requireSsPointOrdinaryAddress(address a) {
    require(to_mathint(a) > 65535 && !SS_START_SCENE_CONTRACT(a) && a != _ssAMMHook.poolManager(),
        "SCOPE: the example's accounts and tokens are ordinary addresses");
}

// The deployment: the hook's parties apart from each other, and the key and settings the factory opens the pool with.
function pinSsPointDeployment(address owner, address issuer) {
    requireSsPointOrdinaryAddress(owner);
    requireSsPointOrdinaryAddress(issuer);
    requireSsPointOrdinaryAddress(ghostSsCore);
    requireSsPointOrdinaryAddress(ghostSsInitializer);
    requireSsPointOrdinaryAddress(ghostSsPoolKeyCurrencyZero);
    requireSsPointOrdinaryAddress(ghostSsPoolKeyCurrencyOne);
    require(to_mathint(_ssAMMHook) > 65535 && to_mathint(_ssAMMHook.poolManager()) > 65535,
        "SCOPE: the hook and the PoolManager are ordinary addresses");
    require(owner != issuer && owner != ghostSsCore && owner != ghostSsInitializer
        && owner != ghostSsPoolKeyCurrencyZero && owner != ghostSsPoolKeyCurrencyOne,
        "SCOPE: the Guarantor is an account of its own");
    require(issuer != ghostSsCore && issuer != ghostSsInitializer
        && issuer != ghostSsPoolKeyCurrencyZero && issuer != ghostSsPoolKeyCurrencyOne,
        "SCOPE: the Issuer is an account of its own");
    require(ghostSsCore != ghostSsInitializer
        && ghostSsCore != ghostSsPoolKeyCurrencyZero && ghostSsCore != ghostSsPoolKeyCurrencyOne
        && ghostSsInitializer != ghostSsPoolKeyCurrencyZero && ghostSsInitializer != ghostSsPoolKeyCurrencyOne,
        "SCOPE: the core, the factory and the two tokens are four contracts");
    require(_ssAMMHook.metaVifiAtDeployExt() == ghostSsCore, "SCOPE: the hook is bound to its own core");
    require(ghostSsPoolKeyHooks == _ssAMMHook && ghostSsPoolKeyFee24 == 0 && ghostSsPoolKeyTickSpacing24 == 1,
        "SCOPE: the pool key the factory builds, fee 0 and tick spacing 1");
    // (config: config/ars.config.toml currency.ssamm.amplification, currency.ssamm.commitment_lock)
    require(_ssAMMHook.amplification() == 1000 && _ssAMMHook.commitmentLock() == 604800,
        "SCOPE: the peso file's amplification of 1,000 and commitment lock of 7 days");
    require(ghostERC20Decimals8[ghostSsPoolKeyCurrencyZero] == 18
        && ghostERC20Decimals8[ghostSsPoolKeyCurrencyOne] == 18
        && ghostSsWadScaleZero64 == 1 && ghostSsWadScaleOne64 == 1,
        "SCOPE: both legs have 18 decimals, as the peso file gives");
}

// Who opened the pool, and where the hook stands. ViFiFactory opens the pool, so _beforeInitialize records it as the
// initializer, and bindCurrency admits no one else. It lists a currency on the word of the core's keeper alone.
function pinSsPointFactoryAndFlags(address owner, address issuer) {
    require(ghostSsInitializer == ghostMvCvlFactory, "SCOPE: the core's factory opened the pool and bound the hook");
    requireSsPointOrdinaryAddress(ghostMvCvlKeeper);
    require(ghostMvCvlKeeper != owner && ghostMvCvlKeeper != issuer && ghostMvCvlKeeper != ghostSsCore
        && ghostMvCvlKeeper != ghostSsInitializer
        && ghostMvCvlKeeper != ghostSsPoolKeyCurrencyZero && ghostMvCvlKeeper != ghostSsPoolKeyCurrencyOne,
        "SCOPE: the core's keeper is an account of its own");
    // SSAMM_HOOK_FLAGS of ViFiFactory, 1<<13 | 1<<11 | 1<<9 | 1<<7 | 1<<3, in the low fourteen bits of the address.
    require(to_mathint(_ssAMMHook) % 16384 == 10888,
        "SCOPE: the hook's address carries exactly the v4 flags the factory demands");
}

// The pool in v4 as the factory opens it. Two legs of 18 decimals give the parity price 2^96, at tick 0, and it stays:
// the hook takes every swap whole and refuses liquidity.
function pinSsPointPoolInV4() {
    address pm = _ssAMMHook.poolManager();
    bytes32 pid = ghostPoolManagerPoolId(ghostSsPoolKeyCurrencyZero, ghostSsPoolKeyCurrencyOne,
        require_uint24(ghostSsPoolKeyFee24), require_int24(ghostSsPoolKeyTickSpacing24), ghostSsPoolKeyHooks);
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 79228162514264337593543950336
        && ghostPoolManagerTick[pm][pid] == 0,
        "SCOPE: the parity price the factory opens the pool at, both legs of 18 decimals");
    require(ghostPoolManagerLiquidity128[pm][pid] == 0 && ghostPoolManagerLpFee24[pm][pid] == 0,
        "SCOPE: no v4 liquidity and no v4 fee in the pool, as the factory opens it");
}

// The token model has five holders a token and three a claim, their balances adding up to its supply. A pinned holder
// must be among them: one left out holds its tokens on top of the supply, which no ERC20 allows.
function pinSsPointHolders() {
    address pm = _ssAMMHook.poolManager();
    require(ERC20_ACCOUNT_BOUNDS(ghostSsPoolKeyCurrencyZero, pm)
        && ERC20_ACCOUNT_BOUNDS(ghostSsPoolKeyCurrencyOne, pm),
        "SCOPE: the PoolManager is one of the five holders of each token");
    require(ERC6909_ACCOUNT_BOUNDS(pm, require_uint256(to_mathint(ghostSsPoolKeyCurrencyZero)), _ssAMMHook)
        && ERC6909_ACCOUNT_BOUNDS(pm, require_uint256(to_mathint(ghostSsPoolKeyCurrencyOne)), _ssAMMHook),
        "SCOPE: the hook is one of the three holders of each of its two claims in the PoolManager");
}

// The pool's books after the two deposits: no swap, no withdrawal, no escrow, and no rent, as the vault takes all fees.
function pinSsPointBooks(address owner, address issuer) {
    require(ghostSsReserveZero128 == SS_POINT_FIAT_RESERVE() && ghostSsReserveOne128 == SS_POINT_RWA_RESERVE(),
        "SCOPE: the reserves are the seed and the two deposits");
    require(SS_CLAIMS_ON(_ssAMMHook.poolManager(), ghostSsPoolKeyCurrencyZero) == SS_POINT_FIAT_RESERVE()
        && SS_CLAIMS_ON(_ssAMMHook.poolManager(), ghostSsPoolKeyCurrencyOne) == SS_POINT_RWA_RESERVE(),
        "SCOPE: the hook's claims are its reserves, nobody has donated");
    require(ghostERC20Balances128[ghostSsPoolKeyCurrencyZero][_ssAMMHook.poolManager()] >= SS_POINT_FIAT_RESERVE()
        && ghostERC20Balances128[ghostSsPoolKeyCurrencyOne][_ssAMMHook.poolManager()] >= SS_POINT_RWA_RESERVE(),
        "SCOPE: the PoolManager holds the tokens behind those claims");
    require(ghostSsShares256[0] == MINIMUM_LIQUIDITY_SS_CVL() && ghostSsShares256[issuer] == SS_POINT_ISSUER_SHARES()
        && ghostSsShares256[owner] == SS_POINT_OWNER_SHARES()
        && (forall address a. a != 0 && a != issuer && a != owner => ghostSsShares256[a] == 0),
        "SCOPE: the locked minimum, the Issuer's shares and the Guarantor's, no others");
    require(ghostSsTotalShares256
            == MINIMUM_LIQUIDITY_SS_CVL() + SS_POINT_ISSUER_SHARES() + SS_POINT_OWNER_SHARES()
        && ghostSsTotalPending256 == 0
        && (forall address a. ghostSsPendingShares256[a] == 0 && ghostSsUnlockAt256[a] == 0),
        "SCOPE: nobody has asked to withdraw yet");
    require(ghostSsEscrowTotalZero128 == 0 && ghostSsEscrowTotalOne128 == 0
        && (forall address a. ghostSsEscrowZeroOf256[a] == 0 && ghostSsEscrowOneOf256[a] == 0),
        "SCOPE: no payout has been refused");
    // The peso file sets currency.fee.alpha_bps to 10,000, the whole fee to the vault.
    require(ghostMvCvlRentIndex256[ghostSsCurrencyId] == 0
        && (forall address a. ghostSsRentDebtOf256[a] == 0 && ghostSsRentPendingOf256[a] == 0),
        "SCOPE: no rent accrues while the vault takes every fee, as the peso file sets");
}

// The whole start, and the core's call for the Guarantor in 2026.
function setupSsPendingWidthPoint(env e, address owner, address issuer) {
    setupssAMMHookValidState(e);
    requireSsAMMHookAdmittedStart();
    requireSsAMMHookAdmittedCall(e);
    pinSsPointDeployment(owner, issuer);
    pinSsPointFactoryAndFlags(owner, issuer);
    pinSsPointPoolInV4();
    pinSsPointHolders();
    pinSsPointBooks(owner, issuer);
    setupPoolManagerUnlocked(_ssAMMHook.poolManager());
    require(e.msg.sender == ghostSsCore && e.msg.value == 0, "SCOPE: the core makes the call for the Guarantor");
    require(e.block.timestamp >= 1767225600 && e.block.timestamp < 1798761600, "SCOPE: a block in 2026");
}
