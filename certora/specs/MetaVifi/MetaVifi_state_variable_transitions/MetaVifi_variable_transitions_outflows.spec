// The ways the protocol's USDC may leave. Own file: by topic only; it could join variable_transitions_fiat_claim.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-VT-21: USDC leaves the core only by a float draw, contraction, claim, fee, deposit or USDC-fiat liquidity add.
// SCOPE: baseline functions only, without the swap functions and four cut functions
// SCOPE: addLiquidity with rwaFiat equal to USDC pays the hook in USDC
// UNSAFE: conf cuts expansion, contraction from every property
rule vtMvCoreUsdcLeavesOnlyThroughItsPayouts(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_MV(f) && !REGISTRATION_DOOR_MV(f) } {
    SETUP_MV(e, e);

    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];

    f(e, args);

    assert(ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] < usdcBefore
        => f.selector == sig:drawFloat(uint256).selector
            || f.selector == sig:contraction(bytes32, int256, address, bytes).selector
            || f.selector == sig:claimFiat(bytes32, uint256).selector
            || f.selector == sig:claimRent(bytes32, address).selector
            || f.selector == sig:collectManagerFee(address, uint256).selector
            || f.selector == sig:deployIdle(address, uint256).selector
            || (f.selector == sig:addLiquidity(bytes32, address, uint256, uint256, uint256).selector
                && ghostMvOneCurrencyRwaFiat == _MetaVifi.usdc()),
        "the core's USDC leaves only through its payouts");
}
