// At a set valuation, deposits and mints add exactly their amount to core cash and fees, none to the vault. Own file: its own definitions.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_deposit_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_real_start_definitions.spec";

// --- high_level ---

// UM-HL-04: at a fixed valuation, a deposit adds exactly its amount to protocol cash and fees.
rule hlUmDepositAddsExactlyItsAssetsToTheCore(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    mathint coreMoneyBefore = ghostMvAU256 + ghostMvTU256;

    _VifiUSDC.deposit(e, assets, receiver);

    assert(ghostMvAU256 + ghostMvTU256 == coreMoneyBefore + assets,
        "every deposited dollar lands in the core's float or the purse");
}

// UM-HL-05: at a fixed valuation, a mint adds exactly its cost to protocol cash and fees.
rule hlUmMintAddsExactlyWhatItChargesToTheCore(env e, uint256 shares, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    mathint coreMoneyBefore = ghostMvAU256 + ghostMvTU256;

    uint256 assets = _VifiUSDC.mint(e, shares, receiver);

    assert(ghostMvAU256 + ghostMvTU256 == coreMoneyBefore + assets,
        "every dollar a minter pays lands in the core's float or the purse");
}

// UM-HL-06: a deposit leaves the vault holding exactly the USDC it held before.
rule hlUmDepositLeavesTheVaultsUsdcAsItWas(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    address usdc = _VifiUSDC.asset();
    mathint vaultUsdcBefore = ghostERC20Balances128[usdc][_VifiUSDC];

    _VifiUSDC.deposit(e, assets, receiver);

    assert(ghostERC20Balances128[usdc][_VifiUSDC] == vaultUsdcBefore,
        "the core pulls in every dollar the depositor sends the vault");
}

// UM-HL-07: a mint leaves the vault holding exactly the USDC it held before.
rule hlUmMintLeavesTheVaultsUsdcAsItWas(env e, uint256 shares, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    address usdc = _VifiUSDC.asset();
    mathint vaultUsdcBefore = ghostERC20Balances128[usdc][_VifiUSDC];

    _VifiUSDC.mint(e, shares, receiver);

    assert(ghostERC20Balances128[usdc][_VifiUSDC] == vaultUsdcBefore,
        "the core pulls in every dollar the minter sends the vault");
}

// --- reachability ---

// UM-RC-04: a deposit can move the protocol's cash through the protocol's own code.
// NOTE: Shown one second before epoch 1 closes, the vault as its first deposit of one dollar leaves it, no fee set yet.
rule rcUmADepositReachesTheCoresFloat(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    umPinDepositPoint(e, assets, receiver, _VifiUSDC.asset());
    umPinTheVaultAfterItsFirstDeposit(e, receiver);

    mathint floatBefore = _MetaVifi.aU(e);

    _VifiUSDC.deposit(e, assets, receiver);

    satisfy(_MetaVifi.aU(e) != floatBefore, "a deposit can change the float the core itself stores");
}

// --- reverts ---

// UM-RV-03: a deposit cannot be priced while another protocol operation is still running.
rule rvUmDepositRefusesInsideACoreDoor(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    umStartInsideACoreDoor();

    _VifiUSDC.deposit@withrevert(e, assets, receiver);
    bool reverted = lastReverted;

    assert(reverted, "no shares are sold while a core door is still running");
}

// UM-RV-04: a mint cannot be priced while another protocol operation is still running.
rule rvUmMintRefusesInsideACoreDoor(env e, uint256 shares, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    umStartInsideACoreDoor();

    _VifiUSDC.mint@withrevert(e, shares, receiver);
    bool reverted = lastReverted;

    assert(reverted, "no shares are minted while a core door is still running");
}
