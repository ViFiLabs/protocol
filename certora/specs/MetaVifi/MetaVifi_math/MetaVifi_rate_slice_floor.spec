// The protocol rate is FT supply over RT supply, rounded down. Own file: it runs on the core library's rate harness alone.

import "../../shared/math.spec";
import "../../shared/tokens/erc20.spec";
import "../setup/math/MetaVifi_rate_slice_definitions.spec";

// MV-UT-114: the protocol rate is the FT supply over the RT supply times 10^18, rounded down.
rule utMvTheProtocolRateIsTheSupplyRatioFloored(bytes32 id) {
    mathint fiatSupply = ghostERC20TotalSupply256[_CoreLibRate.ftOf(id)];
    mathint redemptionSupply = ghostERC20TotalSupply256[_CoreLibRate.rtOf(id)];

    mathint rate = _CoreLibRate.pROf(id);

    assert(redemptionSupply * rate <= fiatSupply * 10^18 && fiatSupply * 10^18 < redemptionSupply * (rate + 1),
        "the protocol rate is the supply ratio rounded down");
}
