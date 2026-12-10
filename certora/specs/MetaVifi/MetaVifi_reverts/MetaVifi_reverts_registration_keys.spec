// Which pool keys the registration's key check refuses. Own file: it runs on the airlock key harness alone.

methods {
    function checkKeys(bytes32, DataTypes.Currency, address) external envfree;

    // SAFE: a getter of the core's one-shot factory binding, asked of the contract checkKeys runs in; never reverts
    function _.factory() external => ghostKeysFactory expect address ALL;

    // SAFE: ViFiFactory.vpammHook is a getter of an immutable and never reverts
    function _.vpammHook() external => ghostKeysVpammHook expect address ALL;

    // SAFE: a hook's poolKey is a getter of the key the hook bound and never reverts
    function _.poolKey() external => keysPoolKeyCVL(calledContract) expect AirlockLibKeysHarness.PoolKey ALL;
}

// The factory the core is bound to, as checkKeys reads it.
persistent ghost address ghostKeysFactory;

// The vpAMM hook the factory names.
persistent ghost address ghostKeysVpammHook;

// The key each hook reports it is bound to, one row per hook address.
persistent ghost mapping(address => address) ghostKeysHookCurrency0;

persistent ghost mapping(address => address) ghostKeysHookCurrency1;

persistent ghost mapping(address => mathint) ghostKeysHookFee24 {
    axiom forall address h. ghostKeysHookFee24[h] >= 0 && ghostKeysHookFee24[h] <= max_uint24;
}

persistent ghost mapping(address => mathint) ghostKeysHookTickSpacing24 {
    axiom forall address h. ghostKeysHookTickSpacing24[h] >= -8388608 && ghostKeysHookTickSpacing24[h] <= 8388607;
}

persistent ghost mapping(address => address) ghostKeysHookHooks;

function keysPoolKeyCVL(address h) returns AirlockLibKeysHarness.PoolKey {
    AirlockLibKeysHarness.PoolKey key;
    require(key.currency0 == ghostKeysHookCurrency0[h] && key.currency1 == ghostKeysHookCurrency1[h]
        && to_mathint(key.fee) == ghostKeysHookFee24[h] && to_mathint(key.tickSpacing) == ghostKeysHookTickSpacing24[h]
        && key.hooks == ghostKeysHookHooks[h],
        "SAFE: the key is the one the hook reports");
    return key;
}

// Whether the hook at h reports the key with these five fields.
function keysHookReports(address h, address c0, address c1, mathint fee, mathint tickSpacing, address hooks)
    returns bool
{
    return ghostKeysHookCurrency0[h] == c0 && ghostKeysHookCurrency1[h] == c1 && ghostKeysHookFee24[h] == fee
        && ghostKeysHookTickSpacing24[h] == tickSpacing && ghostKeysHookHooks[h] == hooks;
}

// Whether a key's two legs are a and b in sorted order.
function keysPairsSorted(address c0, address c1, address a, address b) returns bool {
    address lo = a < b ? a : b;
    address hi = a < b ? b : a;
    return c0 == lo && c1 == hi;
}

// Whether a hooked key names a hook that reports that very key and pairs a and b in sorted order.
function keysHookedKeyWellFormed(address c0, address c1, mathint fee, mathint tickSpacing, address hooks, address a,
    address b) returns bool
{
    return hooks != 0 && keysPairsSorted(c0, c1, a, b) && keysHookReports(hooks, c0, c1, fee, tickSpacing, hooks);
}

// --- reverts ---

// MV-RV-141: the key check refuses a vpAMM key off the sorted FT-RT pair, a wrong order flag, or a foreign hook.
rule rvMvKeyCheckRefusesAVpammKeyOffItsPairOrderOrHook(bytes32 id, DataTypes.Currency c, address usdc) {
    address ft = c.ft;
    address rt = c.rt;
    address lo = ft < rt ? ft : rt;
    bool offPair = !keysPairsSorted(c.vpammKey.currency0, c.vpammKey.currency1, ft, rt);
    bool flagOff = c.ftIsCurrency0 != (lo == ft);
    bool otherHook = c.vpammKey.hooks != ghostKeysVpammHook;

    checkKeys@withrevert(id, c, usdc);
    bool reverted = lastReverted;

    assert(offPair || flagOff || otherHook => reverted,
        "a vpAMM key off its pair, its token order or the factory's hook is refused");
}

// MV-RV-142: the key check refuses a stable pool key off the sorted FT-rwaFiat pair or without its own hook.
rule rvMvKeyCheckRefusesAnSsammKeyOffItsPairOrUnbound(bytes32 id, DataTypes.Currency c, address usdc) {
    bool wellFormed = keysHookedKeyWellFormed(c.ssammKey.currency0, c.ssammKey.currency1, c.ssammKey.fee,
        c.ssammKey.tickSpacing, c.ssammKey.hooks, c.ft, c.rwaFiat);

    checkKeys@withrevert(id, c, usdc);
    bool reverted = lastReverted;

    assert(!wellFormed => reverted, "an ssAMM key with no hook, off its pair or unbound is refused");
}

// MV-RV-143: the key check refuses a VARQ key that charges a fee.
rule rvMvKeyCheckRefusesAVarqKeyWithAFee(bytes32 id, DataTypes.Currency c, address usdc) {
    bool charges = c.varqKey.fee != 0;

    checkKeys@withrevert(id, c, usdc);
    bool reverted = lastReverted;

    assert(charges => reverted, "a VARQ key that charges a fee is refused");
}

// MV-RV-144: the key check refuses a VARQ key off the sorted FT-USDC pair, with no hook or another key's hook.
rule rvMvKeyCheckRefusesAVarqKeyOffItsPairOrUnbound(bytes32 id, DataTypes.Currency c, address usdc) {
    bool wellFormed = keysHookedKeyWellFormed(c.varqKey.currency0, c.varqKey.currency1, c.varqKey.fee,
        c.varqKey.tickSpacing, c.varqKey.hooks, c.ft, usdc);

    checkKeys@withrevert(id, c, usdc);
    bool reverted = lastReverted;

    assert(!wellFormed => reverted, "a VARQ key with no hook, off its pair or unbound is refused");
}

// MV-RV-145: the key check refuses no key set whose three keys are well formed.
// NOTE: Pairs sorted; vpAMM hook the factory's, order flag matching; ssAMM, VARQ hooks report their key; VARQ fee zero.
rule rvMvKeyCheckRefusesNoWellFormedKeySet(bytes32 id, DataTypes.Currency c, address usdc) {
    address ft = c.ft;
    address rt = c.rt;
    address lo = ft < rt ? ft : rt;
    bool vpammWellFormed = keysPairsSorted(c.vpammKey.currency0, c.vpammKey.currency1, ft, rt)
        && c.ftIsCurrency0 == (lo == ft) && c.vpammKey.hooks == ghostKeysVpammHook;
    bool ssammWellFormed = keysHookedKeyWellFormed(c.ssammKey.currency0, c.ssammKey.currency1, c.ssammKey.fee,
        c.ssammKey.tickSpacing, c.ssammKey.hooks, ft, c.rwaFiat);
    bool varqWellFormed = c.varqKey.fee == 0 && keysHookedKeyWellFormed(c.varqKey.currency0, c.varqKey.currency1,
        c.varqKey.fee, c.varqKey.tickSpacing, c.varqKey.hooks, ft, usdc);

    checkKeys@withrevert(id, c, usdc);
    bool reverted = lastReverted;

    assert(vpammWellFormed && ssammWellFormed && varqWellFormed => !reverted, "a well-formed key set is never refused");
}
