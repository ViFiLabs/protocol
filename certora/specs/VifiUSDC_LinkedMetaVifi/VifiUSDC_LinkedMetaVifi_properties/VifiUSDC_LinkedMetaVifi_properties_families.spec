// Funding reserves what it records; new shares cost what reaches the core; only claims to it move vault USDC. Own file: by topic only.

import "../VifiUSDC_LinkedMetaVifi_valid_state/VifiUSDC_LinkedMetaVifi_valid_state.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_definitions.spec";
import "../setup/VifiUSDC_LinkedMetaVifi_properties_real_start_definitions.spec";

// One rule over every vault door for each family of the per door copies, the family stated by implication: the
// doors a law lets through, or the effect it forbids. Each rule has a reach beside it.

// --- high_level ---

// UM-HL-15: new funding recorded for the settlement or next epoch reserves exactly that much USDC.
// NOTE: Checked over every call of the vault; the reserved cash is compared with the funding of those two epochs.
rule hlUmACallThatRecordsFundingReservesExactlyThatMuch(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    mathint reservedBefore = ghostMvAResU256;
    mathint paidBefore = umPaidAtAndAfter(settlement);

    f(e, args);

    mathint paidAfter = umPaidAtAndAfter(settlement);
    assert(paidAfter > paidBefore => ghostMvAResU256 - reservedBefore == paidAfter - paidBefore,
        "no call books funding the core has not set aside");
}

// UM-HL-16: at a fixed valuation, new shares cost exactly what reaches protocol cash and fees.
// NOTE: Checked over every call of the vault. Only a deposit, at its amount, or a mint, at the cost it returns,
// may create shares.
rule hlUmNewSharesCostExactlyWhatReachesTheCore(env e, method f, calldataarg args, uint256 amount,
    address receiver)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    mathint supplyBefore = ghostERC20TotalSupply256[_VifiUSDC];
    mathint coreMoneyBefore = ghostMvAU256 + ghostMvTU256;
    mathint taken;

    if (f.selector == sig:deposit(uint256, address).selector) {
        _VifiUSDC.deposit(e, amount, receiver);
        taken = amount;
    } else if (f.selector == sig:mint(uint256, address).selector) {
        taken = _VifiUSDC.mint(e, amount, receiver);
    } else {
        f(e, args);
        taken = 0;
    }

    bool sharesDoor = f.selector == sig:deposit(uint256, address).selector
        || f.selector == sig:mint(uint256, address).selector;
    assert(ghostERC20TotalSupply256[_VifiUSDC] > supplyBefore
        => sharesDoor && ghostMvAU256 + ghostMvTU256 == coreMoneyBefore + taken,
        "only a deposit or a mint creates shares, and the core gains exactly what it took");
}

// UM-HL-17: outside an upgrade, only a claim paid to the vault itself can change the vault's USDC balance.
// NOTE: Checked over every call of the vault; a redemption or a withdrawal runs with its receiver named.
rule hlUmNoCallMovesTheVaultsUsdcButAClaimPaidToItself(env e, method f, calldataarg args, uint256 amount,
    address receiver, address controller)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    address usdc = _VifiUSDC.asset();
    mathint vaultUsdcBefore = ghostERC20Balances128[usdc][_VifiUSDC];

    if (f.selector == sig:redeem(uint256, address, address).selector) {
        _VifiUSDC.redeem(e, amount, receiver, controller);
    } else if (f.selector == sig:withdraw(uint256, address, address).selector) {
        _VifiUSDC.withdraw(e, amount, receiver, controller);
    } else {
        f(e, args);
    }

    bool claimToItself = receiver == _VifiUSDC && (f.selector == sig:redeem(uint256, address, address).selector
        || f.selector == sig:withdraw(uint256, address, address).selector);
    assert(ghostERC20Balances128[usdc][_VifiUSDC] != vaultUsdcBefore => claimToItself,
        "the vault keeps or loses no USDC in a call but a claim it receives");
}

// --- reachability ---

// UM-RC-17: a funding call can record new funding and reserve exactly that much.
rule rcUmAFundingCallCanRecordNewFundingItReserves(env e) {
    setupVifiUSDCLinkedMetaVifiValidState(e);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);
    mathint reservedBefore = ghostMvAResU256;
    mathint paidBefore = umPaidAtAndAfter(settlement);

    _VifiUSDC.fund(e);

    mathint paidAfter = umPaidAtAndAfter(settlement);
    satisfy(paidAfter > paidBefore && ghostMvAResU256 - reservedBefore == paidAfter - paidBefore,
        "a funding call books new funding the core sets aside");
}

// UM-RC-18: a deposit can create shares while its whole amount reaches the protocol's cash and fees.
// NOTE: Shown with the valuation fixed, one second before epoch 1 closes, the vault as its first deposit leaves it.
rule rcUmADepositCanCreateSharesAtItsAmount(env e, uint256 assets, address receiver) {
    setupVifiUSDCLinkedMetaVifiValidState(e);
    umPinDepositPoint(e, assets, receiver, _VifiUSDC.asset());
    umPinTheVaultAfterItsFirstDeposit(e, receiver);

    mathint supplyBefore = ghostERC20TotalSupply256[_VifiUSDC];
    mathint coreMoneyBefore = ghostMvAU256 + ghostMvTU256;

    _VifiUSDC.deposit(e, assets, receiver);

    satisfy(ghostERC20TotalSupply256[_VifiUSDC] > supplyBefore
        && ghostMvAU256 + ghostMvTU256 == coreMoneyBefore + assets,
        "a deposit creates shares while the core gains its amount");
}
