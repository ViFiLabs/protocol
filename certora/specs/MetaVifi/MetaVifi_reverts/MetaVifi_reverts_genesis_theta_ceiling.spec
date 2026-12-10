// A registration with a theta floor above the highest admitted is refused. Own file: the genesis scene with its own overrides.

import "../MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

methods {
    function _MetaVifi.thetaMinCeiling() external returns (uint256) envfree;
}

// --- reverts ---

// MV-RV-152: a currency registration is refused for a theta floor above the core's highest admitted floor.
rule rvMvRegisterCurrencyRefusesAThetaFloorAboveTheCoreBound(env e, bytes32 id, DataTypes.Currency c,
    GenesisMath.Genesis g, uint256 thetaMin)
{
    setupMetaVifiCurrencyGenesisUnzeroed(e);
    require(thetaMin > _MetaVifi.thetaMinCeiling(),
        "SCOPE: a theta floor above the core's highest admitted floor, the case the bound refuses");

    _MetaVifi.registerCurrency@withrevert(e, id, c, g, thetaMin);

    assert(lastReverted, "no currency is registered with a theta floor above the core's bound");
}
