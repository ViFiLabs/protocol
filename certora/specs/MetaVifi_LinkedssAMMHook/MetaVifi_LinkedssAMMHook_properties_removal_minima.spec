// A payout through the core that completes pays at least the owner's FT and fiat minima, in either key order. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// A payout through the core holds each leg to its owner's minimum, the core mapping the two minima to the key's order.

// --- high_level ---

// MS-HL-36: a payout through the protocol that completes returns at least the FT and fiat minima its owner set.
rule hlMsRemovalPaysAtLeastBothMinimaInEitherKeyOrder(env e, bytes32 id, address owner, uint256 minFt,
    uint256 minFiat)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    uint256 ftOut;
    uint256 fiatOut;
    ftOut, fiatOut = _MetaVifi.removeLiquidity(e, id, owner, minFt, minFiat);

    assert(ftOut >= minFt && fiatOut >= minFiat, "a payout returns at least the minimum its owner set on each leg");
}
