// An exact withdrawal's consumption against its USDC: at most two raw units above, and it can pass one unit.

import "ERC4626Adapter_valid_state.spec";
import "setup/ERC4626Adapter_solo_accounting.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupERC4626AdapterModels() {
    setupERC4626AdapterAccountingNeighbours();
}

// The adapter over a vault that keeps its own share accounting, so what a withdrawal consumes is the vault's own
// rounding of the shares it burns.

// EA-HL-13a: an exact withdrawal consumes at most the USDC it pays plus two raw units.
rule hlAyAnExactWithdrawalConsumesAtMostItsUsdcPlusTwoUnits(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    uint256 consumed = _ERC4626Adapter.withdrawExact(e, usdcOut, to);

    assert(to_mathint(consumed) <= usdcOut + 2, "the shares a pull burns are worth at most two units above its USDC");
}

// EA-RC-05: an exact withdrawal can consume over one raw unit more than the USDC it pays.
rule rcAyAnExactWithdrawalCanConsumeMoreThanItsUsdcPlusOneUnit(env e, uint256 usdcOut, address to) {
    setupBaseAYCAdapterValidState(e);

    uint256 consumed = _ERC4626Adapter.withdrawExact(e, usdcOut, to);

    satisfy(to_mathint(consumed) > usdcOut + 1, "a pull can burn shares worth more than one unit above its USDC");
}
