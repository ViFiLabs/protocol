// The state between an epoch's pricing and the close: the pricing is proved to leave it, the close starts from it.

import "VifiUSDC_LinkedMetaVifi_close_share_price_point_definitions.spec";

// What the leaver is owed, 49,808.150702 USDC, which is 49,932.983160 at the price struck less the 0.25% exit fee.
definition UM_OBLIGATION_AT_GENESIS() returns mathint = 49808150702;

// That exit fee, 124.832458 USDC, still queued: the core's float is all reserved for the leaver.
definition UM_FEE_QUEUED_AT_GENESIS() returns mathint = 124832458;

// The epochs after the pricing: the first priced and part funded, the second just opened.
function umEpochsAfterThePricing() returns bool {
    uint64 first = 1;
    uint64 second = 2;
    return ghostVuEpochIndex64 == 2 && ghostVuSettlementEpoch64 == 1
        && ghostVuEpochFulfilled[first] && ghostVuEpochPE256[first] == UM_PRICE_STRUCK_AT_GENESIS()
        && ghostVuEpochSharesRequested256[first] == 49875000000000000000000
        && ghostVuEpochObligation256[first] == UM_OBLIGATION_AT_GENESIS()
        && ghostVuEpochPaid256[first] == 9750000000 && ghostVuEpochDelivered256[first] == 0
        && ghostVuEpochClaimedShares256[first] == 0 && ghostVuEpochExitFeeBps16[first] == 25
        && ghostVuEpochCutoffTime64[first] == 1794268790 && ghostVuEpochEligibleTime64[first] == 1794873590
        && !ghostVuEpochFulfilled[second] && ghostVuEpochSharesRequested256[second] == 0
        && ghostVuEpochObligation256[second] == 0 && ghostVuEpochPaid256[second] == 0
        && ghostVuEpochExitFeeBps16[second] == 25 && ghostVuEpochCutoffTime64[second] == 1795478390
        && ghostVuEpochEligibleTime64[second] == 1796083190
        && ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600;
}

// The vault's shares and what it owes after the pricing: the leaver's shares burned, the claim and the fee booked.
function umVaultAfterThePricing() returns bool {
    return ghostERC20TotalSupply256[_VifiUSDC] == 49875000000000000000000
        && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 0
        && ghostVuOutstandingObligation256 == UM_OBLIGATION_AT_GENESIS()
        && ghostVuPendingFees256 == UM_FEE_QUEUED_AT_GENESIS() && ghostVuFeeDustWad256 == 0
        && ghostVuLastFeeAccrual64 == 1794873590
        && ghostVuEntryFeeBps16 == 25 && ghostVuExitFeeBps16 == 25 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0;
}

// The core's books after the pricing: the whole float reserved for the leaver, every other figure as it was.
function umCoreAfterThePricing() returns bool {
    return ghostMvAU256 == 9750000000 && ghostMvAResU256 == 9750000000 && ghostMvTU256 == 250000000
        && ghostERC20Balances128[_MetaVifi.usdc()][_MetaVifi] == 110000000000
        && ghostMvCurrencyIdsLength == 1 && !ghostMvOneCurrencyTerminated && ghostMvOneCosignedAtOf256 == 0
        && ghostMvOneCurrencySU256 == 100000000000 && ghostMvOneCurrencyHU256 == 0
        && ghostMvOneCurrencyQU256 == 0 && ghostMvOneCurrencyBU256 == 0
        && ghostMvOneCurrencyXR256 == 49999999999999999978180
        && ghostMvOneCurrencyZF256 == 49173000000000000000000004 && ghostMvOneCurrencyZR256 == 21820
        && ghostERC20TotalSupply256[ghostMvOneCurrencyFt] == 66450000000000000000000000
        && ghostERC20TotalSupply256[ghostMvOneCurrencyRt] == 50000000000000000000000;
}

// The co-sign and the close from that state, the currency's pins as before the pricing.
function setupCloseAfterThePricedEpoch(env eCosign, env eClose, bytes32 id) {
    setupMetaVifiValidState(eCosign);
    setupVifiUSDC(eCosign);
    umLinkVaultToCore();
    require(id == ghostMvCurrencyIdOne, "SCOPE: the calls close the registered currency");
    mvPinNavGenesisBooks();
    mvPinNavGenesisParameters();
    mvPinNavGenesisSurroundings(eCosign);
    require(ghostOptimalR(13954500000000000000000001, 50000000000000000000333, 3322500000000000000022149,
        1329000000000000000000) == 9884033678782713277319,
        "PROVED: exitMathOptimalRAtTheGenesisBooksIsTheCodesSize");
    require(umEpochsAfterThePricing() && umVaultAfterThePricing() && umCoreAfterThePricing(),
        "PROVED: hlUmPricingAnEpochAtGenesisLeavesExactlyTheComputedBooks");
    require(_MetaVifi.theta(eCosign, id) == 1000000000000000000, "SCOPE: the stable pool as the Issuer seeded it");

    setupEnv(eClose);
    require(eCosign.msg.value == 0 && eClose.msg.value == 0, "SAFE: neither call is payable");
    require(eCosign.block.timestamp == 1794873600 && eClose.block.timestamp == 1794873601,
        "SCOPE: the co-sign ten seconds after the pricing, the close one second after the co-sign");
    require(eClose.msg.sender == ghostMvKeeper, "SCOPE: the keeper calls, as the door's keeper check admits");
}
