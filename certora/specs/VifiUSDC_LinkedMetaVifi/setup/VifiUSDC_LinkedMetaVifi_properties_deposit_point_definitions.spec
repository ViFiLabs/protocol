// The deposit point: the vault at one dollar a share with epoch 1 open, the core holding one idle dollar and no
// currency, a depositor allowing the vault one dollar. Every pin is a require before the deposit.
function umPinDepositPoint(env e, uint256 assets, address receiver, address usdc) {
    uint64 epoch = 1;
    require(e.msg.sender != _VifiUSDC && e.msg.sender != _MetaVifi && receiver != _VifiUSDC && receiver != _MetaVifi
        && receiver != 0, "SCOPE: a depositor and a receiver outside the vault and the core");
    require(to_mathint(assets) == 1000000, "SCOPE: one dollar deposited");
    require(ghostVuEpochIndex64 == 1 && ghostVuSettlementEpoch64 == 1 && !ghostVuEpochFulfilled[epoch]
        && ghostVuEpochObligation256[epoch] == 0 && ghostVuEpochPaid256[epoch] == 0
        && to_mathint(e.block.timestamp) + 1 == ghostVuEpochCutoffTime64[epoch],
        "SCOPE: epoch 1 open and unpriced, its cutoff one second after the call");
    require(ghostVuEntryFeeBps16 == 0 && ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0
        && ghostVuPendingFees256 == 0 && ghostVuOutstandingObligation256 == 0,
        "SCOPE: no fee rate, no pending fee and no obligation");
    require(ghostERC20TotalSupply256[_VifiUSDC] == 10^18, "SCOPE: a share supply of 1e18");
    require(ghostERC20Balances128[usdc][e.msg.sender] == 1000000
        && ghostERC20Allowances256[usdc][e.msg.sender][_VifiUSDC] == 1000000
        && ghostERC20Balances128[usdc][_VifiUSDC] == 0,
        "SCOPE: the depositor holds and allows the vault one dollar; the vault holds no USDC");
    require(ghostMvPausedUntil256 == 0, "SCOPE: no pause ever set");
    require(ghostMvAU256 == 1000000 && ghostMvAResU256 == 0 && ghostMvTU256 == 0 && ghostMvCurrencyIdsLength == 0
        && ghostMvAycVenuesLength == 0 && ghostERC20Balances128[usdc][_MetaVifi] == 1000000,
        "SCOPE: the core's float of one dollar held idle, no reservation, purse, currency or venue");
    require(!ghostVifiKeeperMarkRefuses[0], "SCOPE: the keeper's mark goes through");
}
