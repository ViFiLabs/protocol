# Reverts: when a call must fail

These rules state exactly when a call must fail: a caller without the role, a pause, a terminated currency, a call
made while a protocol function is running, or a value outside its bounds. Others state calls that must go through,
so a caller is not denied a legitimate operation.

- `MetaVifi_reverts.spec`: role, pause, termination, running-function and bound refusals across the core's external functions.
- `MetaVifi_reverts_baseline_run.spec`: runs those refusals in the core's scene.
- `MetaVifi_reverts_contraction_outside_lock.spec`: the contraction external function's lock refusal on the whole body.
- `MetaVifi_reverts_contraction_lock_cut_run.spec`: the contraction external function's lock refusal, its library call cut to a havoc past the gate.
- `MetaVifi_reverts_cap_cut_passes.spec`: a cap step no higher than a listed venue's cap goes through for an allowed caller.
- `MetaVifi_reverts_delist_holding_value.spec`: a delisting is refused while the venue reports a live value, or a principal or a watermark it cannot retire with.
- `MetaVifi_reverts_relist_retired.spec`: a venue its delisting retired is never listed again.
- `MetaVifi_reverts_relist_retired_admitted_run.spec`: over the core's admitted start, a venue delisted without a principal can be listed again, and one delisted with a principal is refused.
- `MetaVifi_reverts_delist_unread.spec`: a delisting is refused while the venue does not answer its valuation, unless the venue is empty (zero principal that answers, zero watermark).
- `MetaVifi_reverts_deploy_cost_basis_cap.spec`: a deployment is refused when the venue's principal and the amount together exceed its cap.
- `MetaVifi_reverts_deploy_untrusted_read.spec`: a deployment is refused while the venue's read is not trusted.
- `MetaVifi_reverts_deposit_floor.spec`: a Guarantor deposit that mints the owner fewer shares than its floor is refused.
- `MetaVifi_reverts_genesis.spec`: a registration is refused for a caller but the factory, during a pause, for a used id or a low theta floor.
- `MetaVifi_reverts_genesis_run.spec`: runs those four registration refusals in the genesis scene.
- `MetaVifi_reverts_genesis_theta_ceiling.spec`: a registration is refused for a theta floor above the highest admitted floor.
- `MetaVifi_reverts_guarantor_payout_core.spec`: the core adds no refusal to a Guarantor payout the hook makes, terminated or with theta readable.
- `MetaVifi_reverts_hub_and_binders.spec`: a pull above the currency's own hub is refused; the binders refuse the zero address.
- `MetaVifi_reverts_binders_once_set.spec`: once bound, the vault, factory and keeper binders refuse a second binding.
- `MetaVifi_reverts_binders_governance.spec`: the vault, factory and keeper binders refuse a caller the governance does not allow.
- `MetaVifi_reverts_mark_termination.spec`: terminations refused for non-keepers, while running, or when terminated.
- `MetaVifi_reverts_mark_termination_run.spec`: runs the mark calls' refusals in the mark and termination scene.
- `MetaVifi_reverts_declare_cosign_lapse.spec`: a declared termination is refused once its co-sign is seven days old, in the same scene.
- `MetaVifi_reverts_nav_inside_door.spec`: the protocol's NAV cannot be read while a protocol function is running.
- `MetaVifi_reverts_otc_zero_fee.spec`: a nonzero OTC price is refused while the currency's fee is zero, and can be stored at a fee above zero.
- `MetaVifi_reverts_premium_setter_deprecated.spec`: the deprecated OTC premium limit setter reverts for every caller and argument.
- `MetaVifi_reverts_registration_keys.spec`: the key check refuses malformed vpAMM, stable pool and VARQ keys, and no well-formed set.
