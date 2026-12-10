// The fixed code's fee forms, each rounded up to a raw USDC unit: the entry fee a deposit or a mint pays
// (VifiUSDC._entryFee) and the exit fee an epoch's pricing takes from its gross obligation (VifiUSDC.fulfillEpoch).

// The entry fee on gross USDC, rounded up to a raw unit (VifiUSDC._entryFee).
definition VU_ENTRY_FEE_ROUNDED_UP(mathint assets, mathint entry) returns mathint =
    (assets * entry + BPS_VU_CVL() - 1) / BPS_VU_CVL();

// The exit fee on an epoch's gross obligation, rounded up to a raw unit (VifiUSDC.fulfillEpoch).
definition VU_EXIT_FEE_ROUNDED_UP(mathint gross, mathint exitFee) returns mathint =
    (gross * exitFee + BPS_VU_CVL() - 1) / BPS_VU_CVL();
