// What a hub or headroom move leaves of the books nav sums. Own file: a new rule beside the hub move's scene.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-259: a hub or headroom move leaves the books nav sums, and the parked books, as they were.
// NOTE: This scene models nav free per call, so the rule states the books nav reads, not nav itself: the float,
// fee share, hub and headroom on the spot arm, the float, escrow, hub and fee share on the exit arm.
rule utMvAHubOrHeadroomMoveLeavesTheBooksNavSums(env e, method f, calldataarg args)
filtered { f -> f.selector == sig:pushToHub(bytes32, uint256).selector
    || f.selector == sig:pullFromHub(bytes32, uint256).selector
    || f.selector == sig:deployHubToHeadroom(bytes32, uint256).selector
    || f.selector == sig:convertExcessHeadroom(bytes32).selector } {
    SETUP_MV(e, e);

    mathint redemptionDollarsBefore = ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / 10^12;
    mathint spotBefore = ghostMvAU256 + ghostMvOneCurrencyQU256 + ghostMvOneCurrencyHU256
        + ghostMvOneCurrencySU256 - redemptionDollarsBefore;
    mathint exitBefore = ghostMvAU256 + ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256;
    mathint parkedRBefore = ghostMvOneCurrencyZR256;
    mathint parkedFBefore = ghostMvOneCurrencyZF256;

    f(e, args);

    mathint redemptionDollarsAfter = ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / 10^12;
    assert(ghostMvAU256 + ghostMvOneCurrencyQU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencySU256
        - redemptionDollarsAfter == spotBefore, "the spot arm's books sum as they were");
    assert(ghostMvAU256 + ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256 == exitBefore,
        "the exit arm's books sum as they were");
    assert(ghostMvOneCurrencyZR256 == parkedRBefore && ghostMvOneCurrencyZF256 == parkedFBefore,
        "the parked books are as they were");
}
