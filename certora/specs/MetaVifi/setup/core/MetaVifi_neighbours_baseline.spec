// The neighbours only the baseline's swap and registration functions reach: the VARQ hook, the payer, the factory.

import "MetaVifi_neighbours.spec";
import "../../../hooks/VARQHook/setup/VARQHook_cvl.spec";
import "../../../shared/models/VARQCallback_cvl.spec";
import "../../../shared/models/ViFiFactory_cvl.spec";

// The VARQ hook one registered currency names, and the factory's vpAMM hook its vpAMM key names.
function setupMetaVifiVarqNeighbours(address varqHook, address varq0, address varq1, mathint varqFee,
    mathint varqTickSpacing, address vpHook, address ft)
{
    address usdc = _MetaVifi.usdc();
    require((varq0 == ft && varq1 == usdc) || (varq0 == usdc && varq1 == ft),
        "TRUSTED: registerCurrency's _checkKeys keys the VARQ pool on the FT and the USDC (AirlockLib._checkKeys)");
    require(varqHook != _MetaVifi.poolManager(),
        "TRUSTED: ViFiFactory admits only its VARQ beacon's proxies (isProxy), and the PoolManager is none");
    setupVARQHookCVL(varqHook, _MetaVifi, varq0, varq1, varqFee, varqTickSpacing);
    require(!AYC_VENUE_STAND_IN(varqHook),
        "TRUSTED: the factory deploys the VARQ hook, which is not a listed venue");
    setupViFiFactory(vpHook);
}

// A registration a rule runs as registerCurrency(id, c, g, thetaMin): the factory's checks and the genesis it computes
// on the inputs, and every neighbour the new currency names, as the factory opened them just before it registers.
function setupMetaVifiRegistrationNeighbours(bytes32 id, DataTypes.Currency c, GenesisMath.Genesis g) {
    requireRegistrationViFiFactoryCVL(c, g);
    setupMetaVifiCurrencyNeighbours(id, c.ft, c.rt, c.rwaFiat, c.rateSource,
        c.ssammKey.hooks, c.ssammKey.currency0, c.ssammKey.currency1, c.ssammKey.fee, c.ssammKey.tickSpacing,
        c.vpammKey.currency0, c.vpammKey.currency1, c.vpammKey.fee, c.vpammKey.tickSpacing, c.vpammKey.hooks,
        c.ftIsCurrency0);
    setupssAMMHookCVLFresh(c.ssammKey.hooks);
    setupMetaVifiVarqNeighbours(c.varqKey.hooks, c.varqKey.currency0, c.varqKey.currency1, c.varqKey.fee,
        c.varqKey.tickSpacing, c.vpammKey.hooks, c.ft);
}
