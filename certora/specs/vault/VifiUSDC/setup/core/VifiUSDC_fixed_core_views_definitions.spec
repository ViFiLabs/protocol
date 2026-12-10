// The fixed core's views the vault reads, for the runners that restate the vault's rules on the fixed code: the
// termination gate the fix adds, its answer and its revert free, and the dust test of the fixed vaultLiquidity, under
// which a residual of at most AYC_ROUNDING_DUST is no loss awaiting its mark (MetaVifi.vaultLiquidity).

// Whether a live currency holds the core's termination gate shut.
persistent ghost bool ghostVuFvTerminationPending;

// Whether the gate's view reverts: it reads every live currency's ssAMM hook and checks its subtractions.
persistent ghost bool ghostVuFvTerminationReverts;

// The termination gate's answer, or its revert (MetaVifi.terminationPending).
function vuFvTerminationPendingCVL() returns bool {
    if (ghostVuFvTerminationReverts) {
        revert("the termination gate's view reverts");
    }
    return ghostVuFvTerminationPending;
}

// A loss awaits its mark on the fixed core: a residual above the dust (MetaVifi.vaultLiquidity).
definition VU_FV_LOSS_UNMARKED() returns bool = ghostMvCvlResidual256 > AYC_ROUNDING_DUST_MV_CVL();
