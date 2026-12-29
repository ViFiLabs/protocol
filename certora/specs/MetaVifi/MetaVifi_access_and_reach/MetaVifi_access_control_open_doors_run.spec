// Entry file for MV-AC-06 at the one door its Timeout left open. Own file: the per-door twin.

import "MetaVifi_access_control.spec";

// UNSAFE: conf cuts expansion, contraction from every property

// SCOPE: access_control_open_claim_rent.conf names ONE door by its "method" key, claimRent(bytes32,address), so a
// pass shows MV-AC-06 (acMvOnlyTheGovernanceMovesTheOtcPremiumLimit) at that door alone. access_control.conf timed
// out on it at 75 min with all 32 asserts Verified and only claimRent's sanity check open. The other doors are
// covered by that shipped run, not here: the row may be filled only from its Verified legs plus this twin, never
// from this twin alone. That run also reads setKeeper, setVault and setFactory vacuous
// there, as for the eleven rules of access_control_vault_views.conf; those setters' first binding and refusal are
// MV-RC-60..62, MV-RV-133 and MV-RV-247..249, not this twin.
use rule acMvOnlyTheGovernanceMovesTheOtcPremiumLimit;
