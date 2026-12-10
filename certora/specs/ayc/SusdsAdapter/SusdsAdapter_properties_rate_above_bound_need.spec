// Past twice par, a part the core needs can be refused while the pull of the whole counted value pays. Own file: its own definitions.

import "setup/SusdsAdapter_base.spec";
import "setup/SusdsAdapter_properties_rate_definitions.spec";
import "setup/SusdsAdapter_properties_rate_reverts_definitions.spec";
import "setup/SusdsAdapter_properties_rate_whole_pull_definitions.spec";
import "setup/SusdsAdapter_properties_rate_above_bound_definitions.spec";

// The pins on this conf's models; an override binds only in the spec a conf verifies.
override function setupSusdsAdapterModels() {
    setupSusdsAdapterRateNeighbours();
}

// The core's pulls past twice par, over PSM3 priced at one rate per block: a part the core needs, below the venue's
// counted value, may be refused for its friction while the pocket can pay the whole, and the whole pull then pays.

// --- reachability ---

// SA-RC-09a: past twice par, a part the core needs can be refused while the pull of the whole counted value pays.
rule rcAySusdsPastTwiceParAPartOfTheNeedCanBeRefusedWhileTheWholePullPays(env e, uint256 need) {
    setupBaseAYCAdapterValidState(e);
    require(ghostPSM3RateAt[e.block.timestamp] > 2 * PSM3_RATE_RAY(), "SCOPE: the witness is priced above twice par");

    address usdc = _SusdsAdapter.usdc();
    address core = _SusdsAdapter.metaVifi();
    uint256 value = _SusdsAdapter.valuationInUSDC(e);
    bool partPromised = saRateWithdrawalPromised(e, need, usdc, core);
    bool wholePaid = saWholePullPocketPays(e, value, usdc, core);
    storage before = lastStorage;
    saveSaTwoRunGhostsCVL();

    _SusdsAdapter.withdrawExact@withrevert(e, need, core);
    bool partRefused = lastReverted;
    putBackSaTwoRunGhostsCVL();
    _SusdsAdapter.withdrawExact(e, value, core) at before;

    satisfy(partPromised && wholePaid && need < value && partRefused,
        "a needed part refused past twice par leaves the whole pull to pay the counted value");
}
