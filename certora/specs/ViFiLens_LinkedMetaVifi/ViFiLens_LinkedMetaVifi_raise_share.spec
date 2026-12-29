// With nothing reserved, the lens's realization share is what a raise asks. Own file: the lens beside the core's raise.

import "setup/ViFiLens_LinkedMetaVifi_raise_share_definitions.spec";

// --- high_level ---

// LM-HL-10a: with nothing reserved, a raise first asks each currency the lens's share, capped.
rule hlLmWithNothingReservedARaiseFirstAsksTheLensShare(env e, bytes32 id) {
    setupLensRaiseShare(e);
    require(lensShareListedCVL(id), "SCOPE: a registered currency");
    require(_MetaVifi.aResU() == 0, "SCOPE: nothing is reserved for the vault's redeemers");
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint need = residual - vaultClaim;
    mathint capacity = _MetaVifi.liquidCapacity(id);

    mathint share = realizationShare(e, id);
    _MetaVifi.raise(e);

    mathint capped = share < capacity ? share : capacity;
    mathint stillOpen = need - ghostLensShareRaisedBefore[id];
    mathint due = capped < stillOpen ? capped : stillOpen;
    // A currency with a share is passed over only once earlier pulls have raised the whole need
    if (ghostLensShareAsked[id]) {
        assert(share > 0 => ghostLensShareFirstAsk[id] == due * 10^12, "the first ask is the capped share");
    } else {
        assert(share == 0 || ghostLensShareRaised == need, "a currency with a share is asked");
    }
}

// --- revert ---

// LM-RV-01: with nothing reserved, the lens refuses a share exactly when no raise can ask one.
rule rvLmTheLensRefusesAShareExactlyWhenNoRaiseCanAskOne(env e, bytes32 id) {
    setupLensRaiseShare(e);
    require(lensShareListedCVL(id), "SCOPE: a registered currency");
    require(_MetaVifi.aResU() == 0, "SCOPE: nothing is reserved for the vault's redeemers");
    if (_MetaVifi.adapterCount() > 0) {
        setupLensShareVenueSilence(e, _MetaVifi.adapters(e, 0));
    }
    if (_MetaVifi.adapterCount() > 1) {
        setupLensShareVenueSilence(e, _MetaVifi.adapters(e, 1));
    }
    uint256 residual;
    uint256 vaultClaim;
    residual, vaultClaim = _MetaVifi.impairmentResidual(e);
    mathint total = _MetaVifi.liquidCapacityTotal();

    realizationShare@withrevert(e, id);
    bool refused = lastReverted;
    _MetaVifi.raise@withrevert(e);
    bool raised = !lastReverted;

    // A raise that is refused, or that asks no currency, asks no share
    assert(refused <=> residual <= vaultClaim || total == 0, "the lens refuses without a need or a capacity");
    assert(refused => !raised || ghostLensSharePulls == 0, "a raise asks nothing where the lens refuses");
}
