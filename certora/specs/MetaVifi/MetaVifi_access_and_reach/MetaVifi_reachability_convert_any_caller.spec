// Any caller can convert the excess over a cap of one USDC unit or more. Own file: by topic only; it could join reachability.

import "../MetaVifi_state/MetaVifi_valid_state.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_reachability_cuts.spec";

// MV-RC-49: a caller with no role can convert a currency's excess over a cap of one USDC unit or more.
rule rcMvAnyCallerCanConvertExcessOverANonzeroCap(env e, bytes32 id) {
    setupMetaVifiValidState(e);
    require(id == ghostMvCurrencyIdOne, "SCOPE: the currency the one-currency books mirror");
    require(ghostERC20TotalSupply256[ghostMvOneCurrencyRt] >= 10^12,
        "SCOPE: a redemption supply of one USDC unit or more");
    bool noRole = e.msg.sender != ghostMvVault && e.msg.sender != ghostMvFactory && e.msg.sender != ghostMvKeeper
        && !VIFI_GOVERNANCE_ALLOWS(e.msg.sender, _MetaVifi, to_bytes4(sig:convertExcessHeadroom(bytes32).selector));
    mathint headroomBefore = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();

    _MetaVifi.convertExcessHeadroom(e, id);

    mathint headroomAfter = ghostMvOneCurrencySU256
        - ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    satisfy(noRole && headroomAfter < headroomBefore, "a no-role caller converts the escrow above a nonzero cap");
}
