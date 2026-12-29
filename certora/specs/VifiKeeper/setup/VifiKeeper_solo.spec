// The keeper's neighbours: core, factory, Permit2 and governance as models, the PoolManager as the linked relay.

import "VifiKeeper_base.spec";
import "../../MetaVifi/setup/core/MetaVifi_cvl.spec";
import "../../shared/models/ViFiFactory_cvl.spec";
import "../../shared/models/Permit2_cvl.spec";
import "../../shared/models/VifiGovernance_cvl.spec";

// SCOPE: the keeper's own markYield shares the selector and is compiled here, so its entry answers only the core's
// SCOPE: the unlockCallback dispatch is optimistic, so a rule calling unlock from another sender runs the keeper's code
methods {
    // UNSAFE: drops the core's refusals of a mark: NotKeeper, the reentrancy guard, the ledger (MetaVifi.markYield)
    function _.markYield() external => mvMarkYieldCVL() expect uint256 UNRESOLVED;

    // SAFE: the relay calls back the contract that called unlock (UnlockRelay), here the keeper alone
    function _.unlockCallback(bytes data) external => DISPATCHER(true) UNRESOLVED;

    // SAFE: removeLiquidity's unlock, unresolved by the prover, lands only on the linked relay (VifiKeeper._run)
    unresolved external in _VifiKeeper.removeLiquidity(bytes32,uint256,uint256) => DISPATCH [
        UnlockRelay.unlock(bytes)
    ] default ASSERT_FALSE;

    // SAFE: rate never reverts (OracleGate.rate); the keeper only hashes it (VifiKeeper._seedConsentHash)
    function _.rate(bytes32 currencyId) external => vkRateCVL() expect uint256 UNRESOLVED;
}

function vkRateCVL() returns uint256 {
    uint256 answer;
    return answer;
}

// Binds the models to the keeper: the core and the factory as the setups of their models state them, the core's
// USDC apart from the compiled contracts and the core, and the keeper's Permit2 apart from the keeper.
function setupVifiKeeperNeighbours() {
    address core = _VifiKeeper.metaVifi();
    address usdc = _VifiKeeper.usdc();
    require(_VifiKeeper.permit2() != _VifiKeeper, "TRUSTED: permit2 is canonical Permit2 (Deploy.keeper)");
    require(core != _VifiKeeper && core != _UnlockRelay,
        "TRUSTED: the core is apart from the keeper (Deploy.keeper)");
    require(usdc != _VifiKeeper && usdc != _UnlockRelay && usdc != core,
        "TRUSTED: the core's USDC is apart (VifiKeeper constructor)");
    setupMetaVifiCvl();
    setupViFiFactory(ghostViFiFactoryVpammHook);
}

// The legs of a currency a rule names, apart from the compiled contracts, the core and each other: the FT a split leg
// the factory deployed over this core; the rwaFiat a plain ERC20 token, free beside USDC (the factory does not check).
function setupVifiKeeperCurrencyLegs(bytes32 id) {
    address core = _VifiKeeper.metaVifi();
    address ft = ghostMvCvlCurrencyFt[id];
    address rwaFiat = ghostMvCvlCurrencyRwaFiat[id];
    setupSplitLeg(ft, core);
    require(ft != _VifiKeeper && ft != _UnlockRelay && ft != core,
        "TRUSTED: the FT is deployed fresh (ViFiFactory.createCurrency)");
    require(rwaFiat != _VifiKeeper && rwaFiat != _UnlockRelay && rwaFiat != core,
        "TRUSTED: the rwaFiat is a listed token apart from the rest");
    require(ft != rwaFiat, "TRUSTED: the ssAMM pairs two tokens (PoolManager.initialize)");
}
