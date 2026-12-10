// An exact withdrawal consumes at most its USDC plus one raw unit, and whether it can consume more. Own file: by topic only.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter over a vault that keeps its own share accounting, so what a withdrawal consumes is the vault's own
// rounding of the shares it burns.

// EA-UT-10: an exact withdrawal from an AYC venue consumes at most the USDC it pays plus one raw unit.
rule utAyAnExactWithdrawalConsumesAtMostItsUsdcPlusOneUnit(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    uint256 consumed = _ERC4626Adapter.withdrawExact(e, usdcOut, to);

    assert(to_mathint(consumed) <= usdcOut + 1, "the shares a pull burns are worth at most one unit above its USDC");
}

// EA-RC-05: an exact withdrawal from an AYC venue can consume more than the USDC it pays plus one raw unit.
rule rcAyAnExactWithdrawalCanConsumeMoreThanItsUsdcPlusOneUnit(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    uint256 consumed = _ERC4626Adapter.withdrawExact(e, usdcOut, to);

    satisfy(to_mathint(consumed) > usdcOut + 1, "a pull can burn shares worth more than one unit above its USDC");
}
