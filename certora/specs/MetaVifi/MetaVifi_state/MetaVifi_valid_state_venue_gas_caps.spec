// A listed venue's gas caps stay in the compiled range. Own file: other core scenes import it without this one's setup.

// SAFE: retyped file level AYC_READ_GAS_MIN, AYC_READ_GAS_MAX, AYC_WRITE_GAS_MIN and AYC_WRITE_GAS_MAX, with no getter.
definition AYC_READ_GAS_MIN_MV_CVL() returns mathint = 50000;
definition AYC_READ_GAS_MAX_MV_CVL() returns mathint = 1200000;
definition AYC_WRITE_GAS_MIN_MV_CVL() returns mathint = 150000;
definition AYC_WRITE_GAS_MAX_MV_CVL() returns mathint = 3000000;

// The functions no invariant here is checked over; the core's run file widens it by its own list.
definition GAS_CAPS_EXCLUDED_FUNCTION_MV(method f) returns bool = f.isView || f.isPure || f.isFallback;

// MV-VS-123: a listed venue's read gas cap is at least the compiled floor of 50,000.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
invariant listedVenueReadGasAtLeastFloor(address venue)
    ghostMvAycListed[venue] => currentContract.ayc.params[venue].readGas >= AYC_READ_GAS_MIN_MV_CVL()
filtered { f -> !GAS_CAPS_EXCLUDED_FUNCTION_MV(f) }

// MV-VS-124: a listed venue's read gas cap is at most the compiled ceiling of 1,200,000.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
invariant listedVenueReadGasAtMostCeiling(address venue)
    ghostMvAycListed[venue] => currentContract.ayc.params[venue].readGas <= AYC_READ_GAS_MAX_MV_CVL()
filtered { f -> !GAS_CAPS_EXCLUDED_FUNCTION_MV(f) }

// MV-VS-125: a listed venue's write gas cap is at least the compiled floor of 150,000.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
invariant listedVenueWriteGasAtLeastFloor(address venue)
    ghostMvAycListed[venue] => currentContract.ayc.params[venue].writeGas >= AYC_WRITE_GAS_MIN_MV_CVL()
filtered { f -> !GAS_CAPS_EXCLUDED_FUNCTION_MV(f) }

// MV-VS-126: a listed venue's write gas cap is at most the compiled ceiling of 3,000,000.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
invariant listedVenueWriteGasAtMostCeiling(address venue)
    ghostMvAycListed[venue] => currentContract.ayc.params[venue].writeGas <= AYC_WRITE_GAS_MAX_MV_CVL()
filtered { f -> !GAS_CAPS_EXCLUDED_FUNCTION_MV(f) }

// MV-VS-127: an unlisted venue has no read gas cap.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
invariant unlistedVenueHasNoReadGas(address venue)
    !ghostMvAycListed[venue] => currentContract.ayc.params[venue].readGas == 0
filtered { f -> !GAS_CAPS_EXCLUDED_FUNCTION_MV(f) }

// MV-VS-128: an unlisted venue has no write gas cap.
// UNSAFE: swaps, registration, the mark, the write-down, the raise and termination are cut; we lose a break in them
invariant unlistedVenueHasNoWriteGas(address venue)
    !ghostMvAycListed[venue] => currentContract.ayc.params[venue].writeGas == 0
filtered { f -> !GAS_CAPS_EXCLUDED_FUNCTION_MV(f) }
