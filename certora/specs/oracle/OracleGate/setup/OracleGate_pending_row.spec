// Waiting print: signed by its deadline, charged in its window, dated no later; none waiting, no charge. Own file: gate invariants read it.

// OG-VS-29: a waiting print is signed by its deadline, and that deadline is at or above the minimum block time.
// NOTE: The fix chain's pending row, as every poke that leaves a print waiting writes it.
invariant pendingPrintSignedByItsDeadlineAboveTheFloor(env e)
    ghostOgPendingRate128 != 0 => (ghostOgPendingPublishedAt64 <= ghostOgPendingDeadline64
        && ghostOgPendingDeadline64 >= MIN_BLOCK_TIMESTAMP())
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// The fix chain's pending row: while the window a waiting print was charged to is the current one, its charge is
// part of the moves spent in that window, as the poke that charged it wrote them.

// OG-VS-30: in its own window, a waiting print's charge is part of the moves spent in that window.
invariant pendingChargeWithinTheSpentMovesOfItsWindow(env e)
    ghostOgPendingRate128 != 0 && ghostOgPendingChargeWindowEnd64 == ghostOgWindowEnd64
        => ghostOgPendingChargeBps32 <= ghostOgMoveAccumBps64
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) {
    requireInvariant pendingChargeClearWhileNothingWaits(e);
    requireInvariant pendingChargeWindowNotAfterTheCurrentWindow(e);
    SETUP_VS_OG(e, eFunc);
} }

// The fix chain's pending row: while no print waits, the row holds no charge. The Curator's reset makes a print
// wait without writing a charge, so the charge invariant above reads this one in its induction step.

// OG-VS-31: while no print waits, the pending row holds no charge.
invariant pendingChargeClearWhileNothingWaits(env e)
    ghostOgPendingRate128 == 0 => (ghostOgPendingChargeWindowEnd64 == 0 && ghostOgPendingChargeBps32 == 0)
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }

// The fix chain's pending row: a charge is never dated to a window ending after the current one, as a poke copies
// the current window's end and a window only rolls forward. The charge invariant above reads this one.

// OG-VS-32: a pending charge is never dated to a window ending after the current one.
invariant pendingChargeWindowNotAfterTheCurrentWindow(env e)
    ghostOgPendingChargeWindowEnd64 <= ghostOgWindowEnd64
filtered { f -> !EXCLUDED_FUNCTION_VS_OG(f) } { preserved with (env eFunc) { SETUP_VS_OG(e, eFunc); } }
