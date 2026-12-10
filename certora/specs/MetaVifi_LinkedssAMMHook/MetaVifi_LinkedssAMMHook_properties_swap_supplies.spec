// A stable swap mints and burns no FT, RT, USDC, rwaFiat or pool shares. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// The token side of a stable swap: every supply the scene models, beside the core's books, which another rule holds.

// --- high_level ---

// MS-HL-39: a stable swap mints and burns no token: the FT, RT, USDC, rwaFiat and pool share supplies stay.
rule hlMsStableSwapMovesNoTokenSupply(env e, address sender, PoolIdLibrary.PoolKey key, Hooks.SwapParams params,
    bytes hookData)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    address usdc = _MetaVifi.usdc();
    mathint ftBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint rtBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];
    mathint usdcBefore = ghostERC20TotalSupply256[usdc];
    mathint rwaFiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRwaFiat];
    mathint sharesBefore = ghostSsTotalShares256 + ghostSsTotalPending256;

    _ssAMMHook.beforeSwap(e, sender, key, params, hookData);

    assert(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == ftBefore
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == rtBefore
        && ghostERC20TotalSupply256[usdc] == usdcBefore
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRwaFiat] == rwaFiatBefore
        && ghostSsTotalShares256 + ghostSsTotalPending256 == sharesBefore,
        "a stable swap mints and burns no token and no share");
}
