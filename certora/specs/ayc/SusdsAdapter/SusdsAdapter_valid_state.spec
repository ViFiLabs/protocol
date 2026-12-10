// Premium bound at most 5000 bps, USDC the Base token its swaps name, core address never zero. Own file: the others import it.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_definitions.spec";

// AY-VS-01: the adapter's premium bound is at most 5000 bps.
invariant premiumBoundIsAtMostTheMaximum()
    to_mathint(_SusdsAdapter.getMaxPremiumBps()) <= MAX_PREMIUM_BPS_AY_CVL()
filtered { f -> !EXCLUDED_FUNCTION_AY(f) }

// AY-VS-02: the adapter's USDC is the Base USDC token its swaps name.
invariant adapterUsdcIsTheBaseUsdc()
    _SusdsAdapter.usdc() == USDC_AY_CVL()
filtered { f -> !EXCLUDED_FUNCTION_AY(f) }

// AY-VS-05: the adapter's protocol address is never zero.
invariant adapterCoreIsNonzero()
    _SusdsAdapter.metaVifi() != 0
filtered { f -> !EXCLUDED_FUNCTION_AY(f) }
