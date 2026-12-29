// At the entry point, an exact USDC input draws the USDC it counts and leaves the hook's FT. Own file: by topic only.

import "setup/VARQHook_LinkedMetaVifi_expansion.spec";

// --- high_level ---

// QM-HL-02a: on the hook's fixed-input path, a USDC input draws exactly the USDC counted.
// NOTE: Runs copies of the exact-in entry functions, checked equal to the source, at loop bound 1.
rule hlQmExactInputExpansionDrawsTheUsdcItBooksAtTheDoor(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address poolManager = _VARQHook.poolManager();
    address usdc = _VARQHook.usdc();
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == usdc && params.amountSpecified < 0,
        "SCOPE: an exact USDC input; QM-HL-05, QM-HL-08 and QM-HL-11 hold the other three cases");
    mathint openBefore = ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactInDoor(e, sender, key, params, hookData);
    int128 specified = _HelperCVL.getSpecifiedDelta(delta);

    assert(ghostPoolManagerCurrencyDelta[poolManager][_VARQHook][usdc] + specified == openBefore,
        "the core takes exactly the USDC the swap books");
}

// QM-HL-03a: on the hook's fixed-input path, a USDC input leaves the hook's FT balance unchanged.
// NOTE: Runs the exact-in doors, checked equal to the source, at loop bound 1, reached at a point no deployment holds.
rule hlQmExactInputExpansionLeavesTheHooksFtUnchangedAtTheDoor(env e, address sender, PoolIdLibrary.PoolKey key,
    Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);

    address input = params.zeroForOne ? key.currency0 : key.currency1;
    address output = params.zeroForOne ? key.currency1 : key.currency0;
    require(input == _VARQHook.usdc() && params.amountSpecified < 0,
        "SCOPE: an exact USDC input; QM-HL-06, QM-HL-09 and QM-HL-12 hold the other three cases");
    mathint heldBefore = ghostERC20Balances128[output][_VARQHook];

    _VARQHook.beforeSwapExactInDoor(e, sender, key, params, hookData);

    assert(ghostERC20Balances128[output][_VARQHook] == heldBefore,
        "the hook passes on exactly the FT the core delivers");
}
