// A donation moves no currency's liquid capacity. Own file: its havoc of every token balance.

import "../../shared/math.spec";
import "../../shared/bitops.spec";
import "../../shared/libraries/FullMath.spec";
import "../../shared/libraries/TickMath.spec";
import "../../shared/libraries/ExitMath.spec";
import "../../shared/tokens/SplitLeg_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";
import "../../shared/models/PoolManager_removal_tie_none.spec";

using AirlockLibDepthCapacityPriceHarness as _AirlockDepthCapacityDonation;

methods {
    function _AirlockDepthCapacityDonation.liquidCapacity(bytes32) external returns (uint256) envfree;
}

// MV-UT-230: a token balance moved by a donation leaves a currency's liquid capacity as it was.
// NOTE: Every holder's balance of every token moves at once, the core's and the PoolManager's among them.
rule utMvADonationLeavesACurrencysLiquidCapacity(bytes32 id) {
    uint256 before = _AirlockDepthCapacityDonation.liquidCapacity(id);

    havoc ghostERC20Balances128;

    uint256 after = _AirlockDepthCapacityDonation.liquidCapacity(id);

    assert(after == before, "the capacity ignores what any account holds");
}
