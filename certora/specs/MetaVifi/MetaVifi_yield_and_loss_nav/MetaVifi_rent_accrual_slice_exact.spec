// One accrual raises the rent index by the Guarantors' share, rounded down. Own file: it runs on the rent harness alone.

import "../../shared/math.spec";
import "../setup/termination/MetaVifi_rent_accrual_slice_definitions.spec";

// MV-UT-148: one accrual raises the rent index by exactly the Guarantors' share per live share, rounded down.
rule utMvAccrualRaisesTheRentIndexByExactlyTheGuarantorsShare(env e, bytes32 id, uint256 betaShare,
    uint256 liveShares) {
    mathint indexBefore = _RentAccrual.rentPerShare(id);

    _RentAccrual.accrueRent(e, id, betaShare, liveShares);

    mathint rise = _RentAccrual.rentPerShare(id) - indexBefore;
    mathint owed = betaShare * USDC_TO_WAD_RENT() * WAD_RENT();
    assert(betaShare == 0 ? rise == 0 : rise * liveShares <= owed && owed < (rise + 1) * liveShares,
        "the index rises by the floor of the share in WAD over the live shares");
}
