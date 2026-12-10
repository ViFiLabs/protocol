// An exact withdrawal consumes at most the USDC it pays plus two raw units. Own file: by topic only.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter's exact withdrawal at its own friction bound of two raw units, over a vault that keeps its own share
// accounting.

// --- unit_tests ---

// EA-UT-10a: an exact withdrawal from an AYC venue consumes at most the USDC it pays plus two raw units.
rule utAyAnExactWithdrawalConsumesAtMostItsUsdcPlusTwoUnits(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    uint256 consumed = _ERC4626Adapter.withdrawExact(e, usdcOut, to);

    assert(to_mathint(consumed) <= usdcOut + 2, "the shares a pull burns are worth at most two units above its USDC");
}
