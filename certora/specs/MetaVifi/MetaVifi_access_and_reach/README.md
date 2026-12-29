Who may move each piece of the core's state, and which of its calls can go through.

Files:
- `MetaVifi_access_control.spec`: who moves pauses, venues, caps, limits, float and fee purse.
- `MetaVifi_access_control_open_doors_run.spec`: only the governance moves the OTC premium limit, checked at one
  external function on its own.
- `MetaVifi_access_control_vault_views_run.spec`: eleven of the access rules, the vault's views answered free and
  without the set-once setters.
- `MetaVifi_reachability.spec`: a minter can raise headroom; an excess conversion can run during a pause, and a caller
  with no role can run one.
- `MetaVifi_reachability_convert_excess_headroom_any_caller_run.spec`: runs the conversion by a caller with no role,
  from one currency a day after its registration.
- `MetaVifi_reachability_binders_first_set.spec`: on an unwired core, governance can bind the vault, the factory and the
  keeper.
- `MetaVifi_reachability_convert_excess_headroom_paused_run.spec`: runs the conversion in a pause, from one currency a
  day after its registration.
- `MetaVifi_reachability_expansion_bracket_run.spec`: a mint below the oracle rate, mulDiv and root bracketed.
- `MetaVifi_reachability_expansion_desk_off_run.spec`: runs a mint below the oracle rate with the desk off, once per
  sign of the amount, bracketed.
- `MetaVifi_reachability_fiat_claim_last.spec`: a fiat claim can take the whole escrow a terminated currency has left.
