// The previews' scene: the core answers the preview's venue reads from one listed venue and its termination gate from
// this file's own ghosts; the gain a venue paid out above its watermark waits for the next mark.

methods {
    // SAFE: a view of the core's venue list; the count is the core model's own ghost (MetaVifi.adapterCount)
    function _.adapterCount() external => require_uint256(ghostMvCvlAdapterCount256) expect uint256 UNRESOLVED;
    // SCOPE: every index answers the scene's one venue (MetaVifi.adapters)
    function _.adapters(uint256 index) external => ghostVuPgVenue expect address UNRESOLVED;
    // SAFE: drops the preview's catch at no cost: the mark too holds a silent venue at its watermark (AycLib.readState)
    function _.valuationInUSDC() external
        => require_uint256(ghostVuPgVenueValue256[calledContract]) expect uint256 UNRESOLVED;
    // SAFE: a view of the paid-out gain the registry holds, the ghost the scene's mark spends (MetaVifi.pendingGain)
    function _.pendingGain() external => require_uint256(ghostVuPgPendingGain256) expect uint256 UNRESOLVED;
}

// The one venue the core lists in this scene.
persistent ghost address ghostVuPgVenue;

// Each venue's live value as its valuationInUSDC reports it, USDC 6 dp; the preview and the mark read this one ghost.
persistent ghost mapping(address => mathint) ghostVuPgVenueValue256 {
    // SAFE: the axiom restates the width of the uint256 value this ghost models.
    axiom forall address v. ghostVuPgVenueValue256[v] >= 0 && ghostVuPgVenueValue256[v] <= max_uint256;
}

// The gain a venue paid out above its watermark that waits for the next mark (registry.pendingGain), USDC 6 dp.
persistent ghost mathint ghostVuPgPendingGain256 {
    // SAFE: the axiom restates the width of the uint256 field this ghost models.
    axiom ghostVuPgPendingGain256 >= 0 && ghostVuPgPendingGain256 <= max_uint256;
}

// Whether a live currency holds the core's termination gate shut.
persistent ghost bool ghostVuPgTerminationPending;

// The scene's line: no fee, one listed venue read at or above its watermark.
function vuPgScene() {
    require(ghostVuEntryFeeBps16 == 0 && ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0,
        "SCOPE: no fee, so a preview and its call differ only by the mark");
    require(ghostMvCvlAdapterCount256 == 1 && ghostVuPgVenue != 0, "SCOPE: the core lists one venue");
    require(ghostVuPgVenueValue256[ghostVuPgVenue] >= ghostMvCvlAycMarked256[ghostVuPgVenue],
        "SCOPE: the venue reads at or above its watermark");
}
