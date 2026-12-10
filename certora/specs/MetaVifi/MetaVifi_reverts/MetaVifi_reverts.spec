// When the core refuses a call: wrong callers, pauses, a call inside a running call. Own file: its run file adds the setup.

import "../setup/core/MetaVifi_reverts_definitions.spec";

// --- reverts ---

// MV-RV-01: the protocol's liquidity report to the vault cannot be read while a protocol function is running.
rule rvMvVaultLiquidityRefusesInsideACoreDoor(env e) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.vaultLiquidity@withrevert(e);
    bool reverted = lastReverted;

    assert(reverted, "no vault liquidity report is given while a core door is still running");
}

// MV-RV-05: the vault cannot add to the protocol's float while a protocol function is running.
rule rvMvPutFloatRefusesInsideACoreDoor(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.putFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(reverted, "no float is added while a core door is still running");
}

// MV-RV-06: a pause is refused for a caller the governance does not allow at once.
rule rvMvPauseRefusesACallerTheGovernanceDoesNotAllow(env e, bool isGlobal, bytes32 ccy, uint256 duration) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:pause(bool, bytes32, uint256).selector);

    _MetaVifi.pause@withrevert(e, isGlobal, ccy, duration);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows pauses or releases");
}

// MV-RV-07: a termination co-sign is refused for a caller the governance does not allow at once.
rule rvMvCosignTerminationRefusesACallerTheGovernanceDoesNotAllow(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:cosignTermination(bytes32).selector);

    _MetaVifi.cosignTermination@withrevert(e, id);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows co-signs a termination");
}

// MV-RV-08: a venue listing is refused for a caller the governance does not allow at once.
rule rvMvListAdapterRefusesACallerTheGovernanceDoesNotAllow(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:listAdapter(address, DataTypes.AdmissionParams).selector);

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows lists a venue");
}

// MV-RV-09: a venue cap step is refused for a caller the governance does not allow at once.
rule rvMvStepAdapterCapRefusesACallerTheGovernanceDoesNotAllow(env e, address venue, uint256 newCap) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender,
        sig:stepAdapterCap(address, uint256, uint256, uint256).selector);

    // Both gas caps kept: AYC_KEEP_GAS_CAP is 0, so the step moves the exposure cap alone
    _MetaVifi.stepAdapterCap@withrevert(e, venue, newCap, 0, 0);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows steps a venue's cap");
}

// MV-RV-10: a venue delisting is refused for a caller the governance does not allow at once.
rule rvMvDelistAdapterRefusesACallerTheGovernanceDoesNotAllow(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:delistAdapter(address).selector);

    _MetaVifi.delistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows delists a venue");
}

// MV-RV-11: an OTC premium limit change is refused for a caller the governance does not allow at once.
rule rvMvSetOtcPremiumLimitRefusesACallerTheGovernanceDoesNotAllow(env e, bytes32 ccy, uint256 premiumLimit) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:setOtcPremiumLimit(bytes32, uint256).selector);

    _MetaVifi.setOtcPremiumLimit@withrevert(e, ccy, premiumLimit);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows sets the premium limit");
}

// MV-RV-12: an OTC floors change is refused for a caller the governance does not allow at once.
rule rvMvSetOtcFloorsRefusesACallerTheGovernanceDoesNotAllow(env e, bytes32 ccy, uint256 floorZF, uint256 floorZR) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:setOtcFloors(bytes32, uint256, uint256).selector);

    _MetaVifi.setOtcFloors@withrevert(e, ccy, floorZF, floorZR);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows sets the OTC floors");
}

// MV-RV-13: a push of float to a hub is refused for a caller the governance does not allow at once.
rule rvMvPushToHubRefusesACallerTheGovernanceDoesNotAllow(env e, bytes32 id, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:pushToHub(bytes32, uint256).selector);

    _MetaVifi.pushToHub@withrevert(e, id, amount);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows pushes float to a hub");
}

// MV-RV-14: a pull from a hub is refused for a caller the governance does not allow at once.
rule rvMvPullFromHubRefusesACallerTheGovernanceDoesNotAllow(env e, bytes32 id, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:pullFromHub(bytes32, uint256).selector);

    _MetaVifi.pullFromHub@withrevert(e, id, amount);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows pulls a hub into the float");
}

// MV-RV-15: a deployment to a venue is refused for a caller the governance does not allow at once.
rule rvMvDeployIdleRefusesACallerTheGovernanceDoesNotAllow(env e, address venue, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:deployIdle(address, uint256).selector);

    _MetaVifi.deployIdle@withrevert(e, venue, amount);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows deploys idle dollars");
}

// MV-RV-16: a manager fee collection is refused for a caller the governance does not allow at once.
rule rvMvCollectManagerFeeRefusesACallerTheGovernanceDoesNotAllow(env e, address to, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool notAllowed = !mvGovernanceAllows(e.msg.sender, sig:collectManagerFee(address, uint256).selector);

    _MetaVifi.collectManagerFee@withrevert(e, to, amount);
    bool reverted = lastReverted;

    assert(notAllowed => reverted, "only a caller the governance allows collects the manager's fees");
}

// MV-RV-17: a defend from the hub is refused for a caller neither a Curator nor allowed at once.
rule rvMvDeployHubToHeadroomRefusesACallerNeitherCuratorNorAllowed(env e, bytes32 id, uint256 d) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool curator = ghostVifiGovernanceIsCurator[e.msg.sender];
    bool allowed = mvGovernanceAllows(e.msg.sender, sig:deployHubToHeadroom(bytes32, uint256).selector);

    _MetaVifi.deployHubToHeadroom@withrevert(e, id, d);
    bool reverted = lastReverted;

    assert(!curator && !allowed => reverted, "only a Curator or a caller the governance allows defends from the hub");
}

// MV-RV-18: a theta sync is refused for any caller but the currency's stable pool hook.
rule rvMvSyncThetaRefusesACallerOtherThanTheHook(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address hookBefore = ghostMvOneCurrencySsammKeyHooks;

    _MetaVifi.syncTheta@withrevert(e, id);
    bool reverted = lastReverted;

    assert(e.msg.sender != hookBefore => reverted, "only the currency's hook syncs its theta clock");
}

// MV-RV-19: a draw on the float is refused for any caller but the vault.
rule rvMvDrawFloatRefusesACallerOtherThanTheVault(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address vaultBefore = ghostMvVault;

    _MetaVifi.drawFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(e.msg.sender != vaultBefore => reverted, "only the vault draws on the float");
}

// MV-RV-20: a deposit into the float is refused for any caller but the vault.
rule rvMvPutFloatRefusesACallerOtherThanTheVault(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address vaultBefore = ghostMvVault;

    _MetaVifi.putFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(e.msg.sender != vaultBefore => reverted, "only the vault puts dollars into the float");
}

// MV-RV-21: a manager fee accrual is refused for any caller but the vault.
rule rvMvAccrueManagerFeeRefusesACallerOtherThanTheVault(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address vaultBefore = ghostMvVault;

    _MetaVifi.accrueManagerFee@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(e.msg.sender != vaultBefore => reverted, "only the vault books a manager fee");
}

// MV-RV-22: a float reservation is refused for any caller but the vault.
rule rvMvReserveFloatRefusesACallerOtherThanTheVault(env e, uint256 ceiling) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address vaultBefore = ghostMvVault;

    _MetaVifi.reserveFloat@withrevert(e, ceiling);
    bool reverted = lastReverted;

    assert(e.msg.sender != vaultBefore => reverted, "only the vault reserves float");
}

// MV-RV-23: a reservation release is refused for any caller but the vault.
rule rvMvReleaseFloatRefusesACallerOtherThanTheVault(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address vaultBefore = ghostMvVault;

    _MetaVifi.releaseFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(e.msg.sender != vaultBefore => reverted, "only the vault releases the reservation");
}

// MV-RV-24: a depth addition is refused for any caller but the keeper.
rule rvMvAddDepthRefusesACallerOtherThanTheKeeper(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.addDepth@withrevert(e, id, usdcFromHub);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper adds depth");
}

// MV-RV-25: a depth removal is refused for any caller but the keeper.
rule rvMvRemoveDepthRefusesACallerOtherThanTheKeeper(env e, bytes32 id, uint256 rOut) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.removeDepth@withrevert(e, id, rOut);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper removes depth");
}

// MV-RV-26: a Guarantor deposit is refused for any caller but the keeper.
rule rvMvAddLiquidityRefusesACallerOtherThanTheKeeper(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.addLiquidity@withrevert(e, id, owner, ftAmount, fiatAmount, minShares);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper deposits for a Guarantor");
}

// MV-RV-27: a Guarantor withdrawal request is refused for any caller but the keeper.
rule rvMvRequestRemoveLiquidityRefusesACallerOtherThanTheKeeper(env e, bytes32 id, address owner, uint256 shares) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.requestRemoveLiquidity@withrevert(e, id, owner, shares);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper starts a Guarantor's withdrawal");
}

// MV-RV-28: a Guarantor withdrawal payout is refused for any caller but the keeper.
rule rvMvRemoveLiquidityRefusesACallerOtherThanTheKeeper(env e, bytes32 id, address owner, uint256 minFt,
    uint256 minFiat)
{
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.removeLiquidity@withrevert(e, id, owner, minFt, minFiat);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper pays a Guarantor's withdrawal");
}

// MV-RV-29: a Guarantor book claim is refused for any caller but the keeper.
rule rvMvClaimBookRefusesACallerOtherThanTheKeeper(env e, bytes32 id, address owner) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.claimBook@withrevert(e, id, owner);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper claims a Guarantor's book");
}

// MV-RV-30: a stable pool sweep is refused for any caller but the keeper.
rule rvMvSweepssAMMRefusesACallerOtherThanTheKeeper(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address keeperBefore = ghostMvKeeper;

    _MetaVifi.sweepssAMM@withrevert(e, id);
    bool reverted = lastReverted;

    assert(e.msg.sender != keeperBefore => reverted, "only the keeper sweeps the stable pool's excess");
}

// MV-RV-31: a push of float to a hub is refused while the protocol or that currency is paused.
rule rvMvPushToHubRefusesWhilePaused(env e, bytes32 id, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PAUSED_AT(e, id);

    _MetaVifi.pushToHub@withrevert(e, id, amount);
    bool reverted = lastReverted;

    assert(paused => reverted, "no float is pushed to a hub during a pause");
}

// MV-RV-32: a pull from a hub is refused while the protocol or that currency is paused.
rule rvMvPullFromHubRefusesWhilePaused(env e, bytes32 id, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PAUSED_AT(e, id);

    _MetaVifi.pullFromHub@withrevert(e, id, amount);
    bool reverted = lastReverted;

    assert(paused => reverted, "no hub is pulled into the float during a pause");
}

// MV-RV-33: a defend from the hub is refused while the protocol or that currency is paused.
rule rvMvDeployHubToHeadroomRefusesWhilePaused(env e, bytes32 id, uint256 d) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PAUSED_AT(e, id);

    _MetaVifi.deployHubToHeadroom@withrevert(e, id, d);
    bool reverted = lastReverted;

    assert(paused => reverted, "no hub dollars move to headroom during a pause");
}

// MV-RV-34: a rent claim is refused while the protocol or that currency is paused.
rule rvMvClaimRentRefusesWhilePaused(env e, bytes32 id, address holder) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PAUSED_AT(e, id);

    _MetaVifi.claimRent@withrevert(e, id, holder);
    bool reverted = lastReverted;

    assert(paused => reverted, "no rent is paid during a pause");
}

// MV-RV-35: a depth addition is refused while the protocol or that currency is paused.
rule rvMvAddDepthRefusesWhilePaused(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PAUSED_AT(e, id);

    _MetaVifi.addDepth@withrevert(e, id, usdcFromHub);
    bool reverted = lastReverted;

    assert(paused => reverted, "no depth is added during a pause");
}

// MV-RV-36: a depth removal is refused while the protocol or that currency is paused.
rule rvMvRemoveDepthRefusesWhilePaused(env e, bytes32 id, uint256 rOut) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PAUSED_AT(e, id);

    _MetaVifi.removeDepth@withrevert(e, id, rOut);
    bool reverted = lastReverted;

    assert(paused => reverted, "no depth is removed during a pause");
}

// MV-RV-37: an expansion is refused while the protocol or that currency is paused.
rule rvMvExpansionRefusesWhilePaused(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PAUSED_AT(e, id);

    _MetaVifi.expansion@withrevert(e, id, amount, recipient, data);
    bool reverted = lastReverted;

    assert(paused => reverted, "no fiat token is issued during a pause");
}

// MV-RV-39: a deposit into the float is refused while the protocol is paused.
rule rvMvPutFloatRefusesWhileTheProtocolIsPaused(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PROTOCOL_PAUSED_AT(e);

    _MetaVifi.putFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(paused => reverted, "no dollars enter the float during a protocol pause");
}

// MV-RV-40: a draw on the float is refused while the protocol is paused.
rule rvMvDrawFloatRefusesWhileTheProtocolIsPaused(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PROTOCOL_PAUSED_AT(e);

    _MetaVifi.drawFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(paused => reverted, "no dollars leave the float during a protocol pause");
}

// MV-RV-41: a manager fee collection is refused while the protocol is paused.
rule rvMvCollectManagerFeeRefusesWhileTheProtocolIsPaused(env e, address to, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PROTOCOL_PAUSED_AT(e);

    _MetaVifi.collectManagerFee@withrevert(e, to, amount);
    bool reverted = lastReverted;

    assert(paused => reverted, "no manager fee is collected during a protocol pause");
}

// MV-RV-42: a deployment to a venue is refused while the protocol is paused.
rule rvMvDeployIdleRefusesWhileTheProtocolIsPaused(env e, address venue, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool paused = MV_PROTOCOL_PAUSED_AT(e);

    _MetaVifi.deployIdle@withrevert(e, venue, amount);
    bool reverted = lastReverted;

    assert(paused => reverted, "no idle dollars go to a venue during a protocol pause");
}

// MV-RV-43: an expansion is refused for a terminated currency.
rule rvMvExpansionRefusesATerminatedCurrency(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.expansion@withrevert(e, id, amount, recipient, data);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency issues no fiat token");
}

// MV-RV-45: a push of float to a hub is refused for a terminated currency.
rule rvMvPushToHubRefusesATerminatedCurrency(env e, bytes32 id, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.pushToHub@withrevert(e, id, amount);
    bool reverted = lastReverted;

    assert(terminated => reverted, "no float is stranded in a closed currency's hub");
}

// MV-RV-46: a pull from a hub is refused for a terminated currency.
rule rvMvPullFromHubRefusesATerminatedCurrency(env e, bytes32 id, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.pullFromHub@withrevert(e, id, amount);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency's hub is not pulled after its close");
}

// MV-RV-47: a depth addition is refused for a terminated currency.
rule rvMvAddDepthRefusesATerminatedCurrency(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.addDepth@withrevert(e, id, usdcFromHub);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency gets no new depth");
}

// MV-RV-48: a depth removal is refused for a terminated currency.
rule rvMvRemoveDepthRefusesATerminatedCurrency(env e, bytes32 id, uint256 rOut) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.removeDepth@withrevert(e, id, rOut);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency's depth is not removed after its close");
}

// MV-RV-49: a defend from the hub is refused for a terminated currency.
rule rvMvDeployHubToHeadroomRefusesATerminatedCurrency(env e, bytes32 id, uint256 d) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.deployHubToHeadroom@withrevert(e, id, d);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency's hub moves to no headroom");
}

// MV-RV-50: an excess headroom conversion is refused for a terminated currency.
rule rvMvConvertExcessHeadroomRefusesATerminatedCurrency(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.convertExcessHeadroom@withrevert(e, id);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency's escrow is not converted to its hub");
}

// MV-RV-58: a desk premium limit is refused for a terminated currency.
rule rvMvSetOtcPremiumLimitRefusesATerminatedCurrency(env e, bytes32 ccy, uint256 premiumLimit) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(ccy);

    _MetaVifi.setOtcPremiumLimit@withrevert(e, ccy, premiumLimit);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency's desk premium limit stays as it closed");
}

// MV-RV-59: desk floors are refused for a terminated currency.
rule rvMvSetOtcFloorsRefusesATerminatedCurrency(env e, bytes32 ccy, uint256 floorZF, uint256 floorZR) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(ccy);

    _MetaVifi.setOtcFloors@withrevert(e, ccy, floorZF, floorZR);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency's desk floors stay as they closed");
}

// MV-RV-60: a fiat claim is refused while the currency is live.
rule rvMvClaimFiatRefusesALiveCurrency(env e, bytes32 id, uint256 fiatAmount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool live = MV_LIVE(id);

    _MetaVifi.claimFiat@withrevert(e, id, fiatAmount);
    bool reverted = lastReverted;

    assert(live => reverted, "a live currency pays no fiat claim");
}

// MV-RV-61: an expansion is refused outside an open PoolManager lock.
rule rvMvExpansionRefusesOutsideALock(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool outsideALock = mvOutsideALock();

    _MetaVifi.expansion@withrevert(e, id, amount, recipient, data);
    bool reverted = lastReverted;

    assert(outsideALock => reverted, "no fiat token is issued outside an open lock");
}

// MV-RV-63: a pause longer than the deployment's maximum is refused.
rule rvMvPauseRefusesADurationAboveTheMax(env e, bool isGlobal, bytes32 ccy, uint256 duration) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    mathint pauseMax = _MetaVifi.pauseMax(e);

    _MetaVifi.pause@withrevert(e, isGlobal, ccy, duration);
    bool reverted = lastReverted;

    assert(to_mathint(duration) > pauseMax => reverted, "no pause outlasts the deployment's maximum");
}

// MV-RV-64: a protocol wide pause that names a currency is refused.
rule rvMvPauseRefusesAGlobalPauseNamingACurrency(env e, bool isGlobal, bytes32 ccy, uint256 duration) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.pause@withrevert(e, isGlobal, ccy, duration);
    bool reverted = lastReverted;

    assert(isGlobal && ccy != to_bytes32(0) => reverted, "only a currency's own pause carries its id");
}

// MV-UT-22: a pause of zero length releases its scope at once.
// NOTE: The scope's deadline becomes the block's own time, which the scope's gate admits.
rule utMvAPauseOfZeroReleasesAtOnce(env e, bool isGlobal, bytes32 ccy) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.pause(e, isGlobal, ccy, 0);

    mathint deadline = isGlobal ? ghostMvPausedUntil256 : ghostMvOnePausedUntilOf256;
    assert(deadline == to_mathint(e.block.timestamp),
        "a pause of zero sets its scope's deadline to the block's own time");
}

// MV-RV-65: a zero desk premium limit is refused.
rule rvMvSetOtcPremiumLimitRefusesAZeroLimit(env e, bytes32 ccy, uint256 premiumLimit) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.setOtcPremiumLimit@withrevert(e, ccy, premiumLimit);
    bool reverted = lastReverted;

    assert(premiumLimit == 0 => reverted, "the desk premium limit is never set to zero");
}

// MV-RV-66: a desk premium limit wider than its 128 bit slot is refused.
rule rvMvSetOtcPremiumLimitRefusesALimitAboveItsSlot(env e, bytes32 ccy, uint256 premiumLimit) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.setOtcPremiumLimit@withrevert(e, ccy, premiumLimit);
    bool reverted = lastReverted;

    assert(to_mathint(premiumLimit) > max_uint128 => reverted, "no desk premium limit is cut to fit its slot");
}

// MV-RV-67: a fiat floor above the compiled ceiling is refused.
rule rvMvSetOtcFloorsRefusesAFiatFloorAboveTheCeiling(env e, bytes32 ccy, uint256 floorZF, uint256 floorZR) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.setOtcFloors@withrevert(e, ccy, floorZF, floorZR);
    bool reverted = lastReverted;

    assert(to_mathint(floorZF) > MAX_OTC_FLOOR_MV_CVL() => reverted, "the fiat floor stays within its ceiling");
}

// MV-RV-68: a redemption floor above the compiled ceiling is refused.
rule rvMvSetOtcFloorsRefusesARedemptionFloorAboveTheCeiling(env e, bytes32 ccy, uint256 floorZF, uint256 floorZR) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.setOtcFloors@withrevert(e, ccy, floorZF, floorZR);
    bool reverted = lastReverted;

    assert(to_mathint(floorZR) > MAX_OTC_FLOOR_MV_CVL() => reverted, "the redemption floor stays within its ceiling");
}

// MV-RV-69: an Allocator's defend from the hub is refused past the defend cap of its window.
rule rvMvDeployHubToHeadroomRefusesAnAllocatorPastTheDefendCap(env e, bytes32 id, uint256 d) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool allocator = !ghostVifiGovernanceIsCurator[e.msg.sender]
        && mvGovernanceAllows(e.msg.sender, sig:deployHubToHeadroom(bytes32, uint256).selector);
    bool pastCap = allocator && VALID_CURRENCY(id) && mvDefendSpentAt(e) + d > mvDefendCap(e);

    _MetaVifi.deployHubToHeadroom@withrevert(e, id, d);
    bool reverted = lastReverted;

    assert(pastCap => reverted, "no Allocator defends past its window's cap");
}

// MV-RV-71: an excess headroom conversion is refused while the escrow sits within the reserve ratio cap.
rule rvMvConvertExcessHeadroomRefusesAnEscrowWithinTheCap(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    mathint redemptionUsd = ghostERC20TotalSupply256[ghostMvOneCurrencyRt] / USDC_TO_WAD_MV_CVL();
    mathint retained = (_MetaVifi.rrMax(e) * redemptionUsd + WAD_MV_CVL() - 1) / WAD_MV_CVL();
    bool withinCap = VALID_CURRENCY(id) && ghostMvOneCurrencySU256 <= retained;

    _MetaVifi.convertExcessHeadroom@withrevert(e, id);
    bool reverted = lastReverted;

    assert(withinCap => reverted, "no escrow the cap keeps moves to the hub");
}

// MV-RV-72: a Guarantor deposit is refused for a terminated currency.
rule rvMvAddLiquidityRefusesATerminatedCurrency(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool terminated = MV_TERMINATED(id);

    _MetaVifi.addLiquidity@withrevert(e, id, owner, ftAmount, fiatAmount, minShares);
    bool reverted = lastReverted;

    assert(terminated => reverted, "a closed currency's pool takes no new Guarantor");
}

// MV-RV-73: a Guarantor's book claim is refused while the currency is live.
rule rvMvClaimBookRefusesALiveCurrency(env e, bytes32 id, address owner) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool live = MV_LIVE(id);

    _MetaVifi.claimBook@withrevert(e, id, owner);
    bool reverted = lastReverted;

    assert(live => reverted, "a live currency's pool pays out no book");
}

// MV-RV-75: a deployment to a venue is refused past the venue's exposure cap.
rule rvMvDeployIdleRefusesAnAmountPastTheVenuesCap(env e, address venue, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    mathint cap = ghostMvAycParamsExposureCap256[venue];

    _MetaVifi.deployIdle@withrevert(e, venue, amount);
    bool reverted = lastReverted;

    assert(cap == 0 || amount > cap => reverted, "no deployment exceeds the venue's own cap");
}

// MV-RV-76: a venue cap raise is refused before the ramp window since the last raise ends.
rule rvMvStepAdapterCapRefusesARaiseBeforeTheRampWindow(env e, address venue, uint256 newCap) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool early = newCap > ghostMvAycParamsExposureCap256[venue]
        && to_mathint(e.block.timestamp) < ghostMvAycCapRaisedAt256[venue] + ghostMvAycRampWindow256;

    // Both gas caps kept: AYC_KEEP_GAS_CAP is 0, so the step moves the exposure cap alone
    _MetaVifi.stepAdapterCap@withrevert(e, venue, newCap, 0, 0);
    bool reverted = lastReverted;

    assert(early => reverted, "a venue's cap rises at most once per ramp window");
}

// MV-RV-77: a venue cap raise is refused for a closed venue.
rule rvMvStepAdapterCapRefusesARaiseOfAClosedVenue(env e, address venue, uint256 newCap) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool closedRaise = newCap > ghostMvAycParamsExposureCap256[venue] && ghostMvAycClosed[venue];

    // Both gas caps kept: AYC_KEEP_GAS_CAP is 0, so the step moves the exposure cap alone
    _MetaVifi.stepAdapterCap@withrevert(e, venue, newCap, 0, 0);
    bool reverted = lastReverted;

    assert(closedRaise => reverted, "a closed venue never reopens");
}

// MV-RV-78: a venue cap step is refused for a venue not listed.
rule rvMvStepAdapterCapRefusesAnUnlistedVenue(env e, address venue, uint256 newCap) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool unlisted = !ghostMvAycListed[venue];

    // Both gas caps kept: AYC_KEEP_GAS_CAP is 0, so the step moves the exposure cap alone
    _MetaVifi.stepAdapterCap@withrevert(e, venue, newCap, 0, 0);
    bool reverted = lastReverted;

    assert(unlisted => reverted, "only a listed venue has a cap to step");
}

// MV-RV-79: a venue listing is refused for a venue already listed.
rule rvMvListAdapterRefusesAListedVenue(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool listed = ghostMvAycListed[venue];

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(listed => reverted, "each venue sits on the list once");
}

// MV-RV-80: a venue listing is refused for a gain ceiling above the whole.
rule rvMvListAdapterRefusesAGainCeilingAboveTheWhole(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(to_mathint(params.maxGainBps) > BPS_MV_CVL() => reverted, "no venue books more gain than its whole value");
}

// MV-RV-81: a venue listing is refused for a price age bound outside one day to thirty days.
rule rvMvListAdapterRefusesAMaxAgeOutOfRange(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool outOfRange = to_mathint(params.maxAge) < AYC_MAX_AGE_MIN_MV_CVL()
        || to_mathint(params.maxAge) > AYC_MAX_AGE_MAX_MV_CVL();

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(outOfRange => reverted, "a venue's price age bound stays between a day and a month");
}

// MV-RV-82: a venue listing is refused for a freeze window longer than the deployment's pause maximum.
rule rvMvListAdapterRefusesAFreezeWindowAboveThePauseMax(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    mathint pauseMax = _MetaVifi.pauseMax(e);

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(to_mathint(params.freezeWindow) > pauseMax => reverted, "no venue freezes longer than a pause can last");
}

// MV-RV-83: a venue listing is refused for a venue that names another protocol.
rule rvMvListAdapterRefusesAVenueOfAnotherCore(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool otherCore = ghostAycVenueMetaVifi[venue] != _MetaVifi;

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(otherCore => reverted, "a listed venue answers to this core");
}

// MV-RV-84: a venue listing is refused for a venue that reports another USDC.
rule rvMvListAdapterRefusesAVenueOfAnotherUsdc(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool otherUsdc = ghostAycVenueUsdc[venue] != _MetaVifi.usdc();

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(otherUsdc => reverted, "a listed venue holds the core's own dollar");
}

// MV-RV-85: a venue listing is refused for a venue that does not settle at once.
rule rvMvListAdapterRefusesAnAsynchronousVenue(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool asynchronous = !ghostAycVenueIsSynchronous[venue];

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(asynchronous => reverted, "a listed venue settles within the call");
}

// MV-RV-86: an expansion is refused while a protocol function is running.
rule rvMvExpansionRefusesInsideACoreDoor(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.expansion@withrevert(e, id, amount, recipient, data);
    bool reverted = lastReverted;

    assert(reverted, "no fiat token is issued while a core door is still running");
}

// MV-RV-88: a draw on the float is refused while a protocol function is running.
rule rvMvDrawFloatRefusesInsideACoreDoor(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.drawFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(reverted, "no float leaves while a core door is still running");
}

// MV-RV-89: a manager fee accrual is refused while a protocol function is running.
rule rvMvAccrueManagerFeeRefusesInsideACoreDoor(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.accrueManagerFee@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(reverted, "no manager fee is booked while a core door is still running");
}

// MV-RV-90: a manager fee collection is refused while a protocol function is running.
rule rvMvCollectManagerFeeRefusesInsideACoreDoor(env e, address to, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.collectManagerFee@withrevert(e, to, amount);
    bool reverted = lastReverted;

    assert(reverted, "no manager fee is paid out while a core door is still running");
}

// MV-RV-91: a float reservation is refused while a protocol function is running.
rule rvMvReserveFloatRefusesInsideACoreDoor(env e, uint256 ceiling) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.reserveFloat@withrevert(e, ceiling);
    bool reverted = lastReverted;

    assert(reverted, "no float is set aside while a core door is still running");
}

// MV-RV-92: a reservation release is refused while a protocol function is running.
rule rvMvReleaseFloatRefusesInsideACoreDoor(env e, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.releaseFloat@withrevert(e, amount);
    bool reverted = lastReverted;

    assert(reverted, "no reservation is let go while a core door is still running");
}

// MV-RV-93: a depth addition is refused while a protocol function is running.
rule rvMvAddDepthRefusesInsideACoreDoor(env e, bytes32 id, uint256 usdcFromHub) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.addDepth@withrevert(e, id, usdcFromHub);
    bool reverted = lastReverted;

    assert(reverted, "no depth is added while a core door is still running");
}

// MV-RV-94: a depth removal is refused while a protocol function is running.
rule rvMvRemoveDepthRefusesInsideACoreDoor(env e, bytes32 id, uint256 rOut) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.removeDepth@withrevert(e, id, rOut);
    bool reverted = lastReverted;

    assert(reverted, "no depth is removed while a core door is still running");
}

// MV-RV-95: an excess headroom conversion is refused while a protocol function is running.
rule rvMvConvertExcessHeadroomRefusesInsideACoreDoor(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.convertExcessHeadroom@withrevert(e, id);
    bool reverted = lastReverted;

    assert(reverted, "no escrow moves to the hub while a core door is still running");
}

// MV-RV-96: a deployment to a venue is refused while a protocol function is running.
rule rvMvDeployIdleRefusesInsideACoreDoor(env e, address venue, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.deployIdle@withrevert(e, venue, amount);
    bool reverted = lastReverted;

    assert(reverted, "no idle dollars go to a venue while a core door is still running");
}

// MV-RV-97: a fiat claim is refused while a protocol function is running.
rule rvMvClaimFiatRefusesInsideACoreDoor(env e, bytes32 id, uint256 fiatAmount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.claimFiat@withrevert(e, id, fiatAmount);
    bool reverted = lastReverted;

    assert(reverted, "no fiat claim is paid while a core door is still running");
}

// MV-RV-98: a rent claim is refused while a protocol function is running.
rule rvMvClaimRentRefusesInsideACoreDoor(env e, bytes32 id, address holder) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.claimRent@withrevert(e, id, holder);
    bool reverted = lastReverted;

    assert(reverted, "no rent is paid while a core door is still running");
}

// MV-RV-99: a Guarantor deposit is refused while a protocol function is running.
rule rvMvAddLiquidityRefusesInsideACoreDoor(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.addLiquidity@withrevert(e, id, owner, ftAmount, fiatAmount, minShares);
    bool reverted = lastReverted;

    assert(reverted, "no Guarantor joins a pool while a core door is still running");
}

// MV-RV-100: a Guarantor withdrawal is refused while a protocol function is running.
rule rvMvRemoveLiquidityRefusesInsideACoreDoor(env e, bytes32 id, address owner, uint256 minFt, uint256 minFiat) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.removeLiquidity@withrevert(e, id, owner, minFt, minFiat);
    bool reverted = lastReverted;

    assert(reverted, "no Guarantor leaves a pool while a core door is still running");
}

// MV-RV-101: a Guarantor's book claim is refused while a protocol function is running.
rule rvMvClaimBookRefusesInsideACoreDoor(env e, bytes32 id, address owner) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.claimBook@withrevert(e, id, owner);
    bool reverted = lastReverted;

    assert(reverted, "no Guarantor's book is paid while a core door is still running");
}

// MV-RV-102: a sweep of the stable pool's excess is refused while a protocol function is running.
rule rvMvSweepssAMMRefusesInsideACoreDoor(env e, bytes32 id) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvStartInsideACoreDoor();

    _MetaVifi.sweepssAMM@withrevert(e, id);
    bool reverted = lastReverted;

    assert(reverted, "no pool excess is swept while a core door is still running");
}

// MV-RV-103: an expansion of a zero amount is refused.
rule rvMvExpansionRefusesAZeroAmount(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.expansion@withrevert(e, id, amount, recipient, data);
    bool reverted = lastReverted;

    assert(amount == 0 => reverted, "an expansion always moves some fiat token");
}

// MV-RV-104: a contraction of a zero amount is refused.
rule rvMvContractionRefusesAZeroAmount(env e, bytes32 id, int256 amount, address recipient, bytes data) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    _MetaVifi.contraction@withrevert(e, id, amount, recipient, data);
    bool reverted = lastReverted;

    assert(amount == 0 => reverted, "a contraction always redeems some fiat token");
}

// MV-RV-105: with no venue listed and the exemption spent, a listing above the initial cap share is refused.
rule rvMvListAdapterRefusesACapAboveTheInitialShare(env e, address venue, DataTypes.AdmissionParams params) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    address usdc = _MetaVifi.usdc();
    mathint held = ghostERC20Balances128[usdc][_MetaVifi];
    bool aboveShare = ghostMvAycExemptionSpent && ghostMvAycVenuesLength == 0
        && to_mathint(params.exposureCap) > held * ghostMvAycRampInitialBps256 / BPS_MV_CVL();

    _MetaVifi.listAdapter@withrevert(e, venue, params);
    bool reverted = lastReverted;

    assert(aboveShare => reverted, "a first cap stays within the ramp's initial share of the dollars");
}

// MV-RV-106: a deployment to a venue not listed is refused.
rule rvMvDeployIdleRefusesAnUnlistedVenue(env e, address venue, uint256 amount) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool unlisted = !ghostMvAycListed[venue];

    _MetaVifi.deployIdle@withrevert(e, venue, amount);
    bool reverted = lastReverted;

    assert(unlisted => reverted, "idle dollars go only to a listed venue");
}

// MV-RV-107: a delisting of a venue not listed is refused.
rule rvMvDelistAdapterRefusesAnUnlistedVenue(env e, address venue) {
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();

    bool unlisted = !ghostMvAycListed[venue];

    _MetaVifi.delistAdapter@withrevert(e, venue);
    bool reverted = lastReverted;

    assert(unlisted => reverted, "only a listed venue leaves the list");
}
