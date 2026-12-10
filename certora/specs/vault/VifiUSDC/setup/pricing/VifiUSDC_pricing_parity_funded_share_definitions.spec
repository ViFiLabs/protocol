// The funded share left of a controller in an epoch, read from the epoch's own books for the two general claim rules.

// The controller's funded shares in an epoch with an obligation: its request times the funding over the obligation,
// floored, as Math.mulDiv rounds it in VifiUSDC._claimable.
definition VU_PP_FUNDED_SHARES(uint64 ep, address c) returns mathint =
    ghostVuRequested256[ep][c] * ghostVuEpochPaid256[ep] / ghostVuEpochObligation256[ep];

// Its funded shares less what it has claimed, floored at zero: VifiUSDC._claimable before its liquidity stop, dust
// clamp and payable check, each of which can only lower it.
definition VU_PP_FUNDED_SHARE_LEFT(uint64 ep, address c) returns mathint =
    ghostVuEpochObligation256[ep] == 0 ? 0
        : (VU_PP_FUNDED_SHARES(ep, c) > ghostVuClaimed256[ep][c]
            ? VU_PP_FUNDED_SHARES(ep, c) - ghostVuClaimed256[ep][c] : 0);
