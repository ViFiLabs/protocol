// The vault takes the adapter's USDC as its asset; the core and USDC addresses are never zero. Own file: the others import it.

import "setup/ERC4626Adapter_base.spec";
import "setup/ERC4626Adapter_definitions.spec";

// AY-VS-03: the adapter's vault takes the adapter's USDC as its asset.
invariant vaultAssetIsTheAdaptersUsdc()
    ghostERC4626VenueAsset[_ERC4626Adapter.vault()] == _ERC4626Adapter.usdc()
filtered { f -> !EXCLUDED_FUNCTION_AY(f) }

// AY-VS-04: the adapter's protocol and USDC addresses are never zero.
invariant adapterCoreAndUsdcAreNonzero()
    _ERC4626Adapter.metaVifi() != 0 && _ERC4626Adapter.usdc() != 0
filtered { f -> !EXCLUDED_FUNCTION_AY(f) }
