When a call of the core must fail, and when it must go through.

How reverts are read:
- Revert rules: breaking a condition makes the call revert.
- Liveness rules: with all conditions met, the call does not revert.

Files:
- `MetaVifi_reverts.spec`: role, pause, termination, reentrancy and bound refusals across the core's functions.
- `MetaVifi_reverts_baseline_run.spec`: runs the core's revert rules in the core's scene.
- `MetaVifi_reverts_binders_governance.spec`: the vault, factory and keeper binders refuse a caller the governance does
  not allow.
- `MetaVifi_reverts_binders_once_set.spec`: each set-once binder of the core refuses a second binding, and its first
  binding is reached.
- `MetaVifi_reverts_contraction_lock_cut_run.spec`: the contraction external function's lock refusal, its library call
  cut to a havoc past the gate.
- `MetaVifi_reverts_contraction_outside_lock.spec`: the contraction external function's lock refusal on the whole body.
- `MetaVifi_reverts_contraction_zero_swap_cut_run.spec`: a contraction's zero amount refusal with its OTC, funding and
  clock legs answered free.
- `MetaVifi_reverts_declare_cosign_lapse.spec`: a declared termination is refused once its co-sign is seven days old.
- `MetaVifi_reverts_delist_holding_value.spec`: a venue with live value, or a principal or a watermark it cannot retire
  with, cannot be delisted.
- `MetaVifi_reverts_deploy_untrusted_read_run.spec`: runs the refusal to deploy into a venue whose read is not trusted,
  the venue answering each read.
- `MetaVifi_reverts_deposit_floor.spec`: a Guarantor deposit that mints the owner fewer shares than its floor is
  refused.
- `MetaVifi_reverts_expansion_gates_swap_cut_run.spec`: an expansion's refusals with its swap legs answered free past
  the gates.
- `MetaVifi_reverts_fiat_claim_paused_point.spec`: one claim on a closed currency, in a pause and at its end.
- `MetaVifi_reverts_force_delist.spec`: when governance may remove a silent venue by force.
- `MetaVifi_reverts_force_delist_admitted_run.spec`: over the core's start as the code leaves it, a silent venue written
  down to zero can be removed by force.
- `MetaVifi_reverts_genesis.spec`: a registration is refused for a caller but the factory, for a used id or a low theta
  floor.
- `MetaVifi_reverts_genesis_run.spec`: runs three registration refusals in the genesis scene.
- `MetaVifi_reverts_genesis_theta_ceiling.spec`: a registration is refused for a theta floor above the highest admitted
  floor.
- `MetaVifi_reverts_guarantor_payout_core.spec`: no core refusal of a Guarantor payout the hook makes, terminated or
  theta readable.
- `MetaVifi_reverts_hub_and_binders.spec`: refusals of a hub pull, a zero binding, an unread delisting, a deployment and
  a reentrant NAV read.
- `MetaVifi_reverts_mark_termination.spec`: terminations refused for non-keepers, while running, or when terminated.
- `MetaVifi_reverts_mark_termination_run.spec`: runs the mark calls' refusals in the mark and termination scene.
- `MetaVifi_reverts_mark_yield_run.spec`: runs the yield mark's two refusals there, the raise answered without its code.
- `MetaVifi_reverts_nav_zero_supply.spec`: the NAV reads at a terminated currency with no supply left.
- `MetaVifi_reverts_otc_zero_fee.spec`: a nonzero OTC price is refused while the currency's fee is zero, and can be
  stored at a fee above zero.
- `MetaVifi_reverts_registration_keys.spec`: the key check refuses malformed vpAMM, stable pool and VARQ keys, and no
  well-formed set.
- `MetaVifi_reverts_relist_retired.spec`: a venue its delisting retired is never listed again.
- `MetaVifi_reverts_relist_retired_admitted_run.spec`: runs the relist reach rules from one start with two
  listed venues.
- `MetaVifi_reverts_terminated_contraction.spec`: no contraction returns while the currency is terminated.
