import "../../shared/env.spec";
import "../../vault/VifiUSDC/setup/VifiUSDC_base.spec";
import "../../MetaVifi/setup/MetaVifi_base.spec";
import "VifiUSDC_LinkedMetaVifi_core_pack.spec";
// The core's sound two currency layer: its heavy libraries are answered by the keyed blocks that layer alone
// chooses, over the keyed rows of the two pinned ids, so the NAV and residual marks read each registered currency.
import "../../MetaVifi/setup/core/MetaVifi_cw3_multi.spec";
// The neighbours the vault's doors reach through the core, by their models: the keeper (mark held neutral), governance,
// the venues and the PoolManager. No vault door reaches the core's swap, Guarantor or rate source neighbours.
import "../../shared/models/VifiKeeper_cvl.spec";
import "../../shared/models/VifiGovernance_cvl.spec";
import "../../ayc/BaseAYCAdapter/setup/BaseAYCAdapter_cvl.spec";
import "../../shared/models/PoolManager_cvl.spec";

// Every conf of this scene makes only the vault parametric: no core function is a door of its own here.
// UNSAFE: no core door is parametric in this scene; the core runs only as the vault calls it
methods {
    function _MetaVifi.usdc() external returns (address) envfree;
    function _MetaVifi.poolManager() external returns (address) envfree;
    function _MetaVifi.currency(bytes32) external returns (DataTypes.Currency) envfree;
}

function setupVifiUSDCLinkedMetaVifi(env e) {
    setupVifiUSDC(e);
    setupMetaVifi(e);
    setupVifiUSDCLinkedMetaVifiCurrencyIds();
    require(e.msg.sender != _MetaVifi,
        "SCOPE: the linked core never opens a transaction, its calls into the vault run inside its own code");
    require(ghostMvVault == _VifiUSDC,
        "TRUSTED: the deploy binds this vault to the core through the one shot setVault");
    require(_VifiUSDC.asset() == _MetaVifi.usdc(),
        "TRUSTED: the deploy builds the vault over the core's own USDC");
    setupVifiUSDCLinkedMetaVifiNeighbours();
    setupVifiUSDCLinkedMetaVifiCoreFacts(e);
}

// The two pinned symbolic ids of the core's floor stand for the registered currencies: at most two, every listed id
// one of them. The count stays free, none, one or two registered; no mode function of the core is called.
function setupVifiUSDCLinkedMetaVifiCurrencyIds() {
    require(forall mathint i. 0 <= i && i < ghostMvCurrencyIdsLength
        => VALID_CURRENCY(ghostMvCurrencyIdsElements[i]),
        "SCOPE: two pinned symbolic ids stand for any registered pair, every listed currency is one of them");
}

// The core's neighbours answered by their models: the keeper the core names, the PoolManager, the listed venues, and
// the legs and vpAMM pool of each registered currency.
function setupVifiUSDCLinkedMetaVifiNeighbours() {
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    setupVifiKeeperModel(ghostMvKeeper, _MetaVifi, _VifiUSDC);
    setupPoolManager(pm);
    setupAycVenues(_MetaVifi, usdc);
    require(ghostMvVenueOne == _AycVenueA && ghostMvVenueTwo == _AycVenueB,
        "SCOPE: the two pinned venues are the two stand in venues, the contracts every listed venue dispatches onto");
    require(usdc != _MetaVifi && pm != _MetaVifi && pm != _VifiUSDC && pm != usdc && !AYC_VENUE_STAND_IN(pm),
        "SCOPE: the USDC and the PoolManager are contracts of their own, apart from the core, vault and both venues");
    require(forall mathint i. 0 <= i && i < ghostMvAycVenuesLength
        => AYC_VENUE_STAND_IN(ghostMvAycVenuesElements[i]),
        "UNSAFE: every listed venue is one of the two stand in venues, so at most two are listed, the bounded regime");
    setupVifiUSDCLinkedMetaVifiCurrency(0);
    setupVifiUSDCLinkedMetaVifiCurrency(1);
}

// The neighbours of the currency at position i of the registry: its two legs and its vpAMM pool, initialized, fee free,
// its hook returning no delta and refusing every donation. A position past the registry or an unknown id names none.
function setupVifiUSDCLinkedMetaVifiCurrency(mathint i) {
    if (i < ghostMvCurrencyIdsLength) {
        DataTypes.Currency c = _MetaVifi.currency@withrevert(ghostMvCurrencyIdsElements[i]);
        if (!lastReverted) {
            address pm = _MetaVifi.poolManager();
            address usdc = _MetaVifi.usdc();
            setupSplitLeg(c.ft, _MetaVifi);
            setupSplitLeg(c.rt, _MetaVifi);
            require(c.ft != c.rt && c.ft != usdc && c.rt != usdc,
                "TRUSTED: both legs are made fresh, apart from each other and the USDC (ViFiFactory.createCurrency)");
            require(c.ft != _MetaVifi && c.ft != _VifiUSDC && c.rt != _MetaVifi && c.rt != _VifiUSDC
                && !AYC_VENUE_STAND_IN(c.ft) && !AYC_VENUE_STAND_IN(c.rt),
                "TRUSTED: the factory deploys the legs as tokens of their own, none is the core, vault or a venue");
            // Pool facts the keyed WaterfallLib twin does not read: it answers the vpAMM position and books free.
            setupPoolManagerPoolInitialized(pm, c.vpammKey.currency0, c.vpammKey.currency1, c.vpammKey.fee,
                c.vpammKey.tickSpacing, c.vpammKey.hooks);
            setupPoolManagerVpammPool(pm, c.vpammKey.currency0, c.vpammKey.currency1, c.vpammKey.fee,
                c.vpammKey.tickSpacing, c.vpammKey.hooks);
        }
    }
}
