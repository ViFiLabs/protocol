// The hook's pool key charges no fee, names this hook and trades USDC on one leg. Own file: the others import it.

import "setup/VARQHook_base.spec";
import "setup/VARQHook_definitions.spec";

// VA-VS-01: the pool key the VARQ hook is bound to charges no pool fee.
invariant boundKeyChargesNoPoolFee(env e)
    ghostVaBoundKeyHooks != 0 => ghostVaBoundKeyFee24 == 0
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } { preserved with (env eFunc) { SETUP_VA(e, eFunc); } }

// VA-VS-02: the pool key the VARQ hook is bound to names this hook.
invariant boundKeyNamesThisHook(env e)
    ghostVaBoundKeyHooks != 0 => ghostVaBoundKeyHooks == _VARQHook
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } {
    preserved beforeInitialize(address sender, PoolIdLibrary.PoolKey key, uint160 sqrtPriceX96) with (env eFunc) {
        SETUP_VA(e, eFunc);
        requireVARQHookKeyNamesThisHook(key.hooks);
    }
    preserved with (env eFunc) { SETUP_VA(e, eFunc); }
}

// VA-VS-03: the pool key the VARQ hook is bound to has USDC as one leg.
invariant boundKeyTradesUsdc(env e)
    ghostVaBoundKeyHooks != 0
        => ghostVaBoundKeyCurrencyZero == _VARQHook.usdc() || ghostVaBoundKeyCurrencyOne == _VARQHook.usdc()
filtered { f -> !EXCLUDED_FUNCTION_VA(f) } { preserved with (env eFunc) { SETUP_VA(e, eFunc); } }
