// The setup of the sUSDS rate properties: the adapter over PSM3 priced at one rate per block, so the sUSDS a call
// leaves keeps the price the call ran at; the helpers the rule file's rules call.

import "SusdsAdapter_base.spec";
import "../SusdsAdapter_valid_state.spec";
import "SusdsAdapter_solo_rate.spec";

// The sUSDS position's value at the block's rate, _grossValueUSD's preview rounded down: 0 with no sUSDS.
function grossValueOfTheAdaptersSusds(env e) returns mathint {
    mathint held = ghostERC20Balances128[SUSDS_AY_CVL()][_SusdsAdapter];
    return held == 0 ? 0 : (held * ghostPSM3RateAt[e.block.timestamp] / PSM3_RATE_RAY()) / 1000000000000;
}

// A venue with a basis, and a pull of at least its valuation: withdrawExact then zeroes the basis on its own
// branch (usdcOut >= value), never by flooring the cut.
function requireASusdsPullOfAtLeastTheValuation(env e, uint256 usdcOut) {
    require(ghostAyPrincipal256 > 0, "SCOPE: a venue that carries a basis, so the pull is what zeroes it");
    uint256 value = _SusdsAdapter.valuationInUSDC(e);
    require(usdcOut >= value, "SCOPE: a pull of at least the venue's valuation before it");
}
