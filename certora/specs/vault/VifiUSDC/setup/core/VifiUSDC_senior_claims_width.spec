// The width pin on the vault's senior claims, imported by the specs whose rules need the holders' NAV to answer.

// The unpaid obligations plus the pending fees, widened to WAD as the holders' NAV widens them, fit 256 bits.
definition VU_SENIOR_CLAIMS_FIT_WIDENED_TO_WAD() returns bool =
    (ghostVuOutstandingObligation256 + ghostVuPendingFees256) * USDC_TO_WAD_VU_CVL() <= max_uint256;
