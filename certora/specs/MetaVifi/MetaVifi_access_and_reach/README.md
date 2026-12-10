# Access control and reachability

These rules state who may move each piece of the core's state: the governance for pauses, co-signs, venues, desk limits
and the defend budget, and the vault for the float reservation. The manager's fee purse grows only by the vault and
shrinks only by the governance. Reach rules show a mint raising headroom, an excess conversion during a pause, and an
unwired core's first binding.

- `MetaVifi_access_control.spec`: pauses, co-signs, venues, caps, desk limits and defend spend change only for allowed callers; the float grows only by the vault or the governance.
- `MetaVifi_reachability.spec`: a minter can raise headroom; an excess conversion can run during a pause.
- `MetaVifi_reachability_expansion_bracket_run.spec`: the same mint as written, mulDiv and root bracketed.
- `MetaVifi_reachability_expansion_desk_off_run.spec`: the same mint with the OTC desk off, once per sign of the amount, mulDiv and root bracketed.
- `MetaVifi_reachability_binders_first_set.spec`: on an unwired core, governance can bind the vault, the factory and the keeper.
- `MetaVifi_reachability_convert_any_caller.spec`: a caller with no role can convert a currency's excess over its cap.
- `MetaVifi_reachability_fiat_claim_last.spec`: a fiat claim can take the whole escrow a terminated currency has left.
