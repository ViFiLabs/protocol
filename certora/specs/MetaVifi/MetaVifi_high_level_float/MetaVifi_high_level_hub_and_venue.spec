// What a hub move and a venue deposit book. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-52: a hub move shifts exactly its amount between the float, the hub and the escrow, and moves no USDC.
rule utMvAHubMoveShiftsExactlyItsAmount(env e, method f, bytes32 id, uint256 amount)
filtered { f -> f.selector == sig:pushToHub(bytes32, uint256).selector
    || f.selector == sig:pullFromHub(bytes32, uint256).selector
    || f.selector == sig:deployHubToHeadroom(bytes32, uint256).selector } {
    SETUP_MV(e, e);

    mathint floatBefore = ghostMvAU256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint usdcBefore = ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi];
    bool push = f.selector == sig:pushToHub(bytes32, uint256).selector;
    bool pull = f.selector == sig:pullFromHub(bytes32, uint256).selector;

    if (push) {
        _MetaVifi.pushToHub(e, id, amount);
    } else if (pull) {
        _MetaVifi.pullFromHub(e, id, amount);
    } else {
        _MetaVifi.deployHubToHeadroom(e, id, amount);
    }

    mathint toFloat = push ? 0 - to_mathint(amount) : (pull ? to_mathint(amount) : 0);
    mathint toHub = push ? to_mathint(amount) : 0 - to_mathint(amount);
    mathint toEscrow = push || pull ? 0 : to_mathint(amount);
    assert(ghostMvAU256 == floatBefore + toFloat && ghostMvOneCurrencyHU256 == hubBefore + toHub
        && ghostMvOneCurrencySU256 == escrowBefore + toEscrow
        && ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == usdcBefore,
        "each book moves by its exact share of the amount, and no USDC");
}

// MV-HL-26: a venue deposit raises its watermark by at most its amount, the float booking the rest as friction.
// NOTE: Where a loss floors the watermark at zero, the float books more.
rule hlMvAVenueDepositRaisesItsWatermarkByAtMostItsAmount(env e, address venue, uint256 amount) {
    SETUP_MV(e, e);

    mathint markedBefore = ghostMvAycMarked256[venue];
    mathint floatBefore = ghostMvAU256;

    _MetaVifi.deployIdle(e, venue, amount);

    mathint rise = ghostMvAycMarked256[venue] - markedBefore;
    assert(rise <= to_mathint(amount)
        && (ghostMvAycMarked256[venue] > 0 => floatBefore - ghostMvAU256 == amount - rise),
        "the watermark rises at most the amount and the float books the rest");
}
