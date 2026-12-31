// Escrow, supply, closed requests and the settlement cursor move only as pricing and funding allow. Own file: by topic only.

import "VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// The keeper's mark moves the core's marks, which the core model redraws.
override function onMarkVifiKeeperCVL(env e) {
    mvMarkYieldEffectCVL();
}

// VU-VT-19: outside an upgrade, the shares the vault holds in escrow leave it only when an epoch is priced.
rule vtVuTheVaultsOwnSharesFallOnlyAtPricing(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint escrowBefore = ghostERC20Balances128[_VifiUSDC][_VifiUSDC];

    f(eFunc, args);

    mathint escrowAfter = ghostERC20Balances128[_VifiUSDC][_VifiUSDC];

    assert(escrowAfter < escrowBefore => f.selector == sig:fulfillEpoch().selector,
        "escrowed shares leave the vault only by the burn that prices an epoch");
}

// VU-VT-20: outside an upgrade, the share supply moves only by a deposit, a mint or an epoch pricing.
rule vtVuShareSupplyMovesOnlyByADepositAMintOrAPricing(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_VU(e, eFunc);

    mathint supplyBefore = ghostERC20TotalSupply256[_VifiUSDC];

    f(eFunc, args);

    mathint supplyAfter = ghostERC20TotalSupply256[_VifiUSDC];

    assert(supplyAfter != supplyBefore =>
        f.selector == sig:deposit(uint256, address).selector || f.selector == sig:mint(uint256, address).selector
        || f.selector == sig:fulfillEpoch().selector,
        "no call but deposit, mint or fulfillEpoch mints or burns a share");
}

// VU-VT-21: an epoch's requested shares never change once its request window has closed.
rule vtVuABatchIsFixedFromItsCutoff(env e, method f, calldataarg args, uint64 ep)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    mathint cutoff = ghostVuEpochCutoffTime64[ep];
    mathint batchBefore = ghostVuEpochSharesRequested256[ep];

    f(eFunc, args);

    mathint batchAfter = ghostVuEpochSharesRequested256[ep];

    assert(cutoff != 0 && to_mathint(eFunc.block.timestamp) >= cutoff => batchAfter == batchBefore,
        "no request joins an epoch whose window has closed");
}

// VU-VT-23: settlement moves past an epoch only once that epoch is fully funded or fully claimed.
rule vtVuSettlementMovesOnlyPastAWholeOrClosedEpoch(env e, method f, calldataarg args)
filtered { f -> !EXCLUDED_FUNCTION_VU(f) } {
    env eFunc;
    SETUP_FULL_VU(e, eFunc);

    uint64 settlement = require_uint64(ghostVuSettlementEpoch64);

    f(eFunc, args);

    mathint settlementAfter = ghostVuSettlementEpoch64;
    mathint paidAfter = ghostVuEpochPaid256[settlement];
    mathint owedAfter = ghostVuEpochObligation256[settlement];
    mathint claimedAfter = ghostVuEpochClaimedShares256[settlement];
    mathint batchAfter = ghostVuEpochSharesRequested256[settlement];

    assert(settlementAfter > to_mathint(settlement) => paidAfter == owedAfter || claimedAfter == batchAfter,
        "the next epoch waits until this one is paid in full or claimed in full");
}
