// The one currency's ssAMM pool and vpAMM key as the factory and the hook leave them, for every joint admitted run.

// A leg's scale, 10 to the power of 18 less its decimals, with at most 18 decimals.
definition MS_WAD_SCALE_CVL(mathint x) returns bool =
        x == 1
        || x == 10^1
        || x == 10^2
        || x == 10^3
        || x == 10^4
        || x == 10^5
        || x == 10^6
        || x == 10^7
        || x == 10^8
        || x == 10^9
        || x == 10^10
        || x == 10^11
        || x == 10^12
        || x == 10^13
        || x == 10^14
        || x == 10^15
        || x == 10^16
        || x == 10^17
        || x == 10^18;

// v4's permission bits, the low 14 bits of a hook's address, and the five the factory demands of the vpAMM hook:
// beforeInitialize, beforeAddLiquidity, beforeSwap, beforeDonate and beforeSwapReturnDelta.
definition MS_HOOK_MASK_CVL() returns mathint = 2^14;
definition MS_VPAMM_HOOK_FLAGS_CVL() returns mathint = 2^13 + 2^11 + 2^7 + 2^5 + 2^3;

// What the factory, the hook and v4's dispatch hold of the registered currency's two pools, read on the storage
// mirrors; the scene's setup already ties the hook's key to the registry's and the hook to the currency's id.
function requireMetaVifiLinkedssAMMHookAdmittedStart() {
    requireMsScalesFrozenFromDecimals();
    requireMsFtLegScaleIsOne();
    requireMsHookBoundByTheFactory();
    requireMsSsammKeyAsTheFactoryBuildsIt();
    requireMsVpammKeyAsTheFactoryBuildsIt();
    requireMsVpammKeySpacingAsV4Admits();
}

// createCurrency opens the ssAMM pool before it registers the currency, and _beforeInitialize freezes each leg's
// scale from its decimals, at most 18, so both scales are powers of ten.
function requireMsScalesFrozenFromDecimals() {
    require(MS_WAD_SCALE_CVL(ghostSsWadScaleZero64) && MS_WAD_SCALE_CVL(ghostSsWadScaleOne64),
        "SAFE: _beforeInitialize freezes wadScale's powers of ten, and createCurrency opens the pool first");
}

// The FT is a fresh SplitLeg of 18 decimals and one leg of the hook's key, so _beforeInitialize freezes its scale
// at one.
function requireMsFtLegScaleIsOne() {
    require((ghostSsPoolKeyCurrencyZero == ghostMvOneCurrencyFt => ghostSsWadScaleZero64 == 1)
        && (ghostSsPoolKeyCurrencyOne == ghostMvOneCurrencyFt => ghostSsWadScaleOne64 == 1),
        "SAFE: the FT is a SplitLeg of 18 decimals, so _beforeInitialize freezes the FT leg's scale at 1");
}

// createCurrency calls initialize itself, so v4 hands the hook the factory as sender, and then binds the hook to the
// core; a hook bound by anyone else makes that initialize revert, and no currency registers on it.
function requireMsHookBoundByTheFactory() {
    require(ghostSsInitializer == ghostMvFactory && ghostSsCore == _MetaVifi,
        "SAFE: createCurrency initializes the hook's pool and binds the hook to the core, or registers nothing");
}

// The factory sorts the ssAMM pool's two legs and keys it with its constant fee and spacing, and the registry stores
// that key, so the registered key and the hook's own are in currency order with fee zero and spacing one.
function requireMsSsammKeyAsTheFactoryBuildsIt() {
    require(to_mathint(ghostMvOneCurrencySsammKeyCurrency0) < to_mathint(ghostMvOneCurrencySsammKeyCurrency1)
            && ghostMvOneCurrencySsammKeyFee24 == 0 && ghostMvOneCurrencySsammKeyTickSpacing24 == 1,
        "SAFE: createCurrency sorts the ssAMM key's legs, then keys it with SSAMM_POOL_FEE and SSAMM_TICK_SPACING");
}

// The factory's constructor makes the vpAMM hook's permission bits its five flags and refuses a vpAMM fee other than
// zero in createCurrency, and the registry checks the key names that hook, a contract apart from the core.
function requireMsVpammKeyAsTheFactoryBuildsIt() {
    require(to_mathint(ghostMvOneCurrencyVpammKeyHooks) % MS_HOOK_MASK_CVL() == MS_VPAMM_HOOK_FLAGS_CVL()
            && ghostMvOneCurrencyVpammKeyHooks != _MetaVifi && ghostMvOneCurrencyVpammKeyFee24 == 0,
        "SAFE: the factory's vpammHook carries VPAMM_HOOK_FLAGS, and createCurrency refuses a nonzero vpAMM fee");
}

// v4's initialize, which createCurrency runs on the vpAMM key before it registers it, refuses a spacing outside
// 1 to 32767.
function requireMsVpammKeySpacingAsV4Admits() {
    require(ghostMvOneCurrencyVpammKeyTickSpacing24 >= 1 && ghostMvOneCurrencyVpammKeyTickSpacing24 <= 32767,
        "TRUSTED: v4's initialize refuses a tick spacing below MIN_TICK_SPACING or above MAX_TICK_SPACING");
}
