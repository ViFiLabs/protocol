// What a hub or headroom move leaves of the core's tokens. Own file: a new rule beside the hub move's scene.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-HL-323: hub and headroom moves leave the core's USDC and both token supplies unchanged.
rule hlMvAHubOrHeadroomMoveLeavesTheCoresUsdcAndSupplies(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:pushToHub(bytes32, uint256).selector
    || f.selector == sig:pullFromHub(bytes32, uint256).selector
    || f.selector == sig:deployHubToHeadroom(bytes32, uint256).selector
    || f.selector == sig:convertExcessHeadroom(bytes32).selector } {
    SETUP_MV(e, e);

    address usdc = _MetaVifi.usdc();
    mathint usdcBefore = ghostERC20Balances128[usdc][_MetaVifi];
    mathint fiatBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyFt];
    mathint redemptionBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt];

    f(e, args);

    assert(ghostERC20Balances128[usdc][_MetaVifi] == usdcBefore, "a hub or headroom move moves no USDC");
    assert(ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == fiatBefore
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == redemptionBefore,
        "a hub or headroom move mints and burns nothing");
}
