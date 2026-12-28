// In a second chosen state, an exact USDC input can go through the core. Own file: its own point.

import "setup/VARQHook_LinkedMetaVifi_expansion_exact_in_point.spec";
import "setup/VARQHook_LinkedMetaVifi_properties_expansion_exact_input_witness_definitions.spec";

// --- reachability ---

// QM-RC-01b: in a second state, a fixed USDC input can pass the hook into a mint.
// NOTE: the exact-in point reach's body at one state, every value a satisfying model of its point gave pinned SCOPE;
// the pool and the summary's range prices are that model's own, which no deployment holds.
rule rcQmThePoolManagerCanCarryAnExactInputExpansionThroughTheCoreAtTheWitnessPoint(env e, address sender,
    PoolIdLibrary.PoolKey key, Hooks.SwapParams params, bytes hookData)
{
    setupVARQHookLinkedMetaVifi(e);
    setupVARQHookLinkedMetaVifiSwap(key);
    address input = params.zeroForOne ? key.currency0 : key.currency1;
    require(input == _VARQHook.usdc(), "SCOPE: the swapper pays USDC in, the expansion door");
    require(params.amountSpecified < 0, "SCOPE: the swapper fixes the USDC it pays");
    requireVARQHookLinkedMetaVifiExactInputPoint(e, sender, params, hookData);
    requireQmExactInputWitnessFullPoint();
    mathint ftSupplyBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];

    bytes4 answer;
    BeforeSwapDeltaLibrary.BeforeSwapDelta delta;
    uint24 feeOverride;
    answer, delta, feeOverride = _VARQHook.beforeSwapExactInDoor(e, sender, key, params, hookData);
    int128 unspecified = _HelperCVL.getUnspecifiedDelta(delta);

    satisfy(answer == to_bytes4(sig:beforeSwap(address, PoolIdLibrary.PoolKey, Hooks.SwapParams, bytes).selector)
        && unspecified < 0 && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] > ftSupplyBefore,
        "an exact USDC input at the witnessed point mints FT in the core through the hook");
}
