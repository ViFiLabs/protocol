// A depth addition moves its amount from the hub into the escrow. Own file: by topic only; it could join high_level.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/core/MetaVifi_high_level_definitions.spec";

// MV-UT-74: a depth addition moves exactly its amount from the hub into the escrow and books no fee.
rule utMvDepthAdditionMovesItsAmountFromTheHubIntoTheEscrow(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");

    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint vaultFeeBefore = ghostMvOneCurrencyQU256;
    mathint rentBookBefore = ghostMvOneCurrencyBU256;

    _MetaVifi.addDepth(e, id, usdcFromHub);

    assert(hubBefore - ghostMvOneCurrencyHU256 == to_mathint(usdcFromHub)
        && ghostMvOneCurrencySU256 - escrowBefore == to_mathint(usdcFromHub)
        && ghostMvOneCurrencyQU256 == vaultFeeBefore && ghostMvOneCurrencyBU256 == rentBookBefore,
        "the hub pays the escrow one for one and both fee books stay");
}
