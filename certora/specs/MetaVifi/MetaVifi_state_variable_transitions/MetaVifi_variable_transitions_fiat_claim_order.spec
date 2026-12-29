// Two fiat claims from one state, run in both orders. Own file: the two orders replay one stored state.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// MV-HL-101: two fiat claims pay the same in either order, up to one raw USDC unit.
// NOTE: Both orders replay one stored state in one block. A floored payout leaves the escrow's share of what is owed as
// it was or higher, by less than one unit over any later claim, so going second pays at most one unit more.
// UNSAFE: both claims run in one block
rule hlMvTwoFiatClaimsPayEachClaimantTheSameInEitherOrder(env e1, env e2, bytes32 id, uint256 fiatOne,
    uint256 fiatTwo)
{
    SETUP_MV(e1, e1);
    setupEnv(e2);
    require(e2.msg.value == 0, "SAFE: no function of this scene is payable");
    require(e2.block.number == e1.block.number && e2.block.timestamp == e1.block.timestamp,
        "SCOPE: the two claims in one block");

    storage init = lastStorage;

    uint256 oneFirst = claimFiat(e1, id, fiatOne);
    uint256 twoSecond = claimFiat(e2, id, fiatTwo);

    uint256 twoFirst = claimFiat(e2, id, fiatTwo) at init;
    uint256 oneSecond = claimFiat(e1, id, fiatOne);

    assert(oneFirst <= oneSecond && oneSecond <= oneFirst + 1,
        "claimant one is paid the same in either order, up to one unit, never less for going second");
    assert(twoFirst <= twoSecond && twoSecond <= twoFirst + 1,
        "claimant two is paid the same in either order, up to one unit, never less for going second");
}
