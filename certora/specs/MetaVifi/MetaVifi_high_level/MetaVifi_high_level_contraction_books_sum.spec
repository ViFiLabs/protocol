// A contraction lowers the escrow, hub and fee books by exactly its payout. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-59: a contraction lowers the escrow, hub and fee books by exactly its payout, its fee rounded up.
rule utMvContractionPaysOutOfTheBooksWithItsFeeRoundedUp(env e, bytes32 id, int256 amount, address recipient,
    bytes data)
{
    setupMetaVifiValidState(e);

    mathint gamma = ghostMvOneCurrencyGamma256;
    mathint escrowAndHubBefore = ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256;
    mathint feeBooksBefore = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256;

    uint256 ftIn;
    uint256 usdcOut;
    ftIn, usdcOut = _MetaVifi.contraction(e, id, amount, recipient, data);

    mathint grossOut = escrowAndHubBefore - (ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256);
    mathint fee = ghostMvOneCurrencyQU256 + ghostMvOneCurrencyBU256 - feeBooksBefore;

    assert(grossOut - fee == to_mathint(usdcOut), "the books fall by exactly the dollars the caller is paid");
    assert(fee * WAD_MV_CVL() >= grossOut * gamma, "the fee on the dollars that leave is never rounded down");
}
