// The core's answers to the vault's checks before a price, at the share price rule's start. Own file: no call is made.

import "../setup/VifiUSDC_LinkedMetaVifi_close_share_price_point_definitions.spec";

// --- reachability ---

// UM-RC-22: at the genesis books, no loss, frozen venue or pending close stops an epoch's pricing.
rule rcUmNothingStopsAnEpochsPricingAtTheGenesisBooks(env ePrice, env eCosign, env eClose, bytes32 id) {
    setupCloseAfterPricing(ePrice, eCosign, eClose, id);

    uint256 reserved;
    uint256 backing;
    bool lossMarked;
    reserved, backing, lossMarked = _MetaVifi.vaultLiquidity(ePrice);
    bool pending = _MetaVifi.terminationPending(ePrice);
    uint256 total;
    address[] unreadable;
    uint256 frozenHeld;
    total, unreadable, frozenHeld = _MetaVifi.aycStatus(ePrice);

    satisfy(lossMarked && !pending && frozenHeld == 0, "the three answers the vault's checks ask for");
}
