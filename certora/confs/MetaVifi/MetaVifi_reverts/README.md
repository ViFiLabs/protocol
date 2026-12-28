Run settings: when a call of the core must fail, and when it must go through.

Files:
- `reverts.conf`: when a call of the core is refused, in the core's scene.
- `reverts_binders_governance.conf`: each set-once binder refuses a caller the governance does not allow.
- `reverts_binders_once_set.conf`: set-once binders refuse a rebinding, a cap cut passes, a cap step with ether reverts.
- `reverts_binders_zero.conf`: the binders refuse the zero address.
- `reverts_contraction_lock_cut.conf`: a contraction's lock refusal with its library call cut.
- `reverts_contraction_outside_lock.conf`: a contraction's lock refusal on the whole body.
- `reverts_contraction_zero_swap_cut.conf`: a contraction's zero amount refusal with its OTC, funding and clock legs
  answered free.
- `reverts_convert_excess_headroom.conf`: converting excess headroom refuses an escrow within the cap.
- `reverts_convert_inside_door.conf`: converting excess headroom refuses inside a core call.
- `reverts_declare_cosign_lapse.conf`: a declaration on a lapsed co-sign.
- `reverts_delist_holding_value.conf`: a delisting refuses a venue holding value or a watermark it cannot retire with.
- `reverts_delist_unread.conf`: a delisting refuses a venue that does not answer.
- `reverts_deploy_cost_basis_cap.conf`: a deployment refuses a venue whose principal and amount pass its cap.
- `reverts_deploy_untrusted_read.conf`: a deployment refuses an untrusted venue read.
- `reverts_deposit_floor.conf`: a Guarantor deposit below its share floor is refused, and one with a floor goes through.
- `reverts_expansion_gates_swap_cut.conf`: an expansion's refusals before the swap, its swap legs answered free.
- `reverts_fiat_claim_paused_point.conf`: from one start: a fiat claim on a closed currency, refused in a pause and paid
  at its end.
- `reverts_force_delist.conf`: when a silent venue may be removed by force.
- `reverts_force_delist_admitted.conf`: a silent venue written down to zero can be removed by force, venues as listed.
- `reverts_genesis.conf`: when a registration is refused, in the genesis scene.
- `reverts_genesis_theta_ceiling.conf`: a theta floor above the core's ceiling.
- `reverts_guarantor_payout_core.conf`: the core adds no refusal to a Guarantor payout the hook makes.
- `reverts_mark_termination.conf`: runs the mark calls' refusals in the mark and termination scene.
- `reverts_mark_termination_enforce_paused.conf`: an enforced termination is refused while paused.
- `reverts_mark_termination_mark_yield.conf`: the yield mark's two refusals.
- `reverts_nav_inside_door.conf`: the nav refuses inside a core call.
- `reverts_nav_zero_supply.conf`: the liquid nav views at a terminated currency with no redemption supply, and its
  reach.
- `reverts_otc_floors.conf`: the desk floors above their ceiling.
- `reverts_otc_zero_fee.conf`: the OTC price setter refuses a nonzero price while the fee is zero.
- `reverts_pull_above_hub.conf`: a pull above the currency's own hub.
- `reverts_registration_keys.conf`: the key check refuses malformed vpAMM, stable pool and VARQ keys, and no well-formed
  set.
- `reverts_relist_retired.conf`: a venue its delisting retired is never listed again.
- `reverts_relist_retired_admitted.conf`: a new listing after a delisting, refused or taken, from one start with two
  listed venues.
- `reverts_terminated_contraction.conf`: a contraction's refusal while the currency is terminated.
