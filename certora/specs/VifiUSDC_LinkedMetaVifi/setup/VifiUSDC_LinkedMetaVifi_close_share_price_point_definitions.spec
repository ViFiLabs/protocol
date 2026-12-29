// The vault and the core at the genesis point. Own file: the shared scene answers the core's nav and close by models.

import "../../vault/VifiUSDC/setup/VifiUSDC_base.spec";
import "../../MetaVifi/setup/termination/MetaVifi_nav_genesis_point_pins.spec";
// The keeper's mark is held neutral: with no venue listed the real mark books nothing.
import "../../shared/models/VifiKeeper_cvl.spec";

methods {
    // SAFE: seven core doors leave the scene; its two rules call none of them, and neither is parametric
    function _MetaVifi.expansion(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;
    function _MetaVifi.contraction(bytes32, int256, address, bytes) external returns (uint256, uint256)
        => NONDET DELETE;
    function _MetaVifi.markYield() external returns (uint256) => NONDET DELETE;
    function _MetaVifi.writeDown(address, uint256, bytes32) external => NONDET DELETE;
    function _MetaVifi.realizeForLoss() external returns (uint256, uint256) => NONDET DELETE;
    function _MetaVifi.enforceTermination(bytes32) external returns (DataTypes.ThetaOutcome, uint256)
        => NONDET DELETE;
    function _MetaVifi.registerCurrency(bytes32, DataTypes.Currency, GenesisMath.Genesis, uint256) external
        => NONDET DELETE;
}

// The price epoch 1 is struck at in that state, 1.001162569634073558 USDC a share, in WAD.
definition UM_PRICE_STRUCK_AT_GENESIS() returns mathint = 1001162569634073558;

// The share price after the close, 0.998837430355913033 USDC a share, in WAD.
definition UM_PRICE_AFTER_GENESIS_CLOSE() returns mathint = 998837430355913033;

// Two holders of 49,875 shares each, one of whom asked to redeem them all in epoch 1, which may be priced now.
function umPinTwoHoldersOneLeaving(env e) {
    uint64 first = 1;
    uint64 second = 2;
    require(e.block.timestamp == 1794873590, "SCOPE: the block in which epoch 1 becomes eligible");
    require(ghostERC20TotalSupply256[_VifiUSDC] == 99750000000000000000000
        && ghostERC20Balances128[_VifiUSDC][_VifiUSDC] == 49875000000000000000000,
        "UNSAFE: the shares two deposits of 50,000 USDC mint, half of them handed in for redemption");
    require(ghostVuEpochIndex64 == 1 && ghostVuSettlementEpoch64 == 1 && !ghostVuEpochFulfilled[first]
        && ghostVuEpochSharesRequested256[first] == 49875000000000000000000 && ghostVuEpochExitFeeBps16[first] == 25
        && ghostVuEpochObligation256[first] == 0 && ghostVuEpochPaid256[first] == 0
        && ghostVuEpochDelivered256[first] == 0 && ghostVuEpochClaimedShares256[first] == 0,
        "UNSAFE: epoch 1 holds the one request and is unpriced, its exit fee 0.25%");
    // (config: config.toml -, -, vault_epochs.cooldown_seconds, vault_epochs.epoch_length_seconds)
    require(ghostVuEpochCutoffTime64[first] == 1794268790 && ghostVuEpochEligibleTime64[first] == 1794873590
        && ghostVuCooldown64 == 604800 && ghostVuEpochLength64 == 1209600,
        "SCOPE: epochs of 14 days with a 7 day wait, as the deployment's config sets");
    require(!ghostVuEpochFulfilled[second] && ghostVuEpochSharesRequested256[second] == 0
        && ghostVuEpochObligation256[second] == 0 && ghostVuEpochPaid256[second] == 0,
        "SCOPE: epoch 2 not opened yet");
    require(ghostVuEntryFeeBps16 == 25 && ghostVuExitFeeBps16 == 25 && ghostVuMgmtFeeBps16 == 0
        && ghostVuPerfFeeBps16 == 0,
        "SCOPE: the vault's fee rates at the deployment's config");
    require(ghostVuPendingFees256 == 0 && ghostVuOutstandingObligation256 == 0 && ghostVuFeeDustWad256 == 0,
        "SCOPE: the entry fees booked, no obligation yet");
}

// The vault bound to the core as the deploy binds them, the keeper's mark by its model.
function umLinkVaultToCore() {
    require(ghostMvVault == _VifiUSDC, "TRUSTED: the deploy binds this vault to the core through setVault");
    require(_VifiUSDC.asset() == _MetaVifi.usdc(), "TRUSTED: the deploy builds the vault over the core's own USDC");
    setupVifiKeeperModel(ghostMvKeeper, _MetaVifi, _VifiUSDC);
}

// Three calls: anyone prices epoch 1, governance co-signs ten seconds later, the keeper closes a second after that.
function setupCloseAfterPricing(env ePrice, env eCosign, env eClose, bytes32 id) {
    setupMetaVifiValidState(ePrice);
    setupVifiUSDC(ePrice);
    umLinkVaultToCore();
    require(id == ghostMvCurrencyIdOne, "SCOPE: the calls close the registered currency");
    require(ePrice.msg.sender != _VifiUSDC, "SCOPE: a caller outside the vault prices the epoch");
    mvPinNavGenesisPoint(ePrice);
    umPinTwoHoldersOneLeaving(ePrice);
    require(ghostMvOneCosignedAtOf256 == 0, "SCOPE: no co-sign when the epoch is priced");
    require(_MetaVifi.theta(ePrice, id) == 1000000000000000000, "SCOPE: the stable pool as the Issuer seeded it");

    setupEnv(eCosign);
    setupEnv(eClose);
    require(eCosign.msg.value == 0 && eClose.msg.value == 0, "SAFE: neither call is payable");
    require(eCosign.block.timestamp == 1794873600 && eClose.block.timestamp == 1794873601,
        "SCOPE: the co-sign ten seconds after the pricing, the close one second after the co-sign");
    require(eClose.msg.sender == ghostMvKeeper, "SCOPE: the keeper calls, as the door's keeper check admits");
}
