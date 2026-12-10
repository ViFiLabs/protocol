// The OTC price setter refuses a nonzero price while the currency's fee is zero. Own file: by topic only.

import "../setup/core/MetaVifi_reverts_definitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";

// --- reverts ---

// MV-RV-246: setting the desk's prices is refused for any nonzero price while the currency's fee is zero.
// NOTE: The deployment's config sets a zero fee; the rule reads no config, so that is its limit, not its claim.
rule rvMvSetOtcPricesRefusesANonzeroPriceWhileTheFeeIsZero(env e, bytes32 ccy, uint256 pFwd, uint256 pRev) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    bool feeZero = VALID_CURRENCY(ccy) && ghostMvOneCurrencyGamma256 == 0;

    _MetaVifi.setOtcPrices@withrevert(e, ccy, pFwd, pRev);
    bool reverted = lastReverted;

    assert(feeZero && (pFwd != 0 || pRev != 0) => reverted, "no nonzero OTC price is stored at a zero fee");
}

// --- reachability ---

// MV-RC-235: at a fee above zero, the setter can store a nonzero forward price.
rule rcMvSetOtcPricesCanStoreAForwardPriceAtAFeeAboveZero(env e, bytes32 ccy, uint256 pFwd, uint256 pRev) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    bool feeAboveZero = VALID_CURRENCY(ccy) && ghostMvOneCurrencyGamma256 > 0;

    _MetaVifi.setOtcPrices(e, ccy, pFwd, pRev);

    satisfy(feeAboveZero && pFwd != 0 && ghostMvOneOtcPremiumLimit128 == pFwd,
        "a nonzero forward price is stored at a fee above zero");
}
