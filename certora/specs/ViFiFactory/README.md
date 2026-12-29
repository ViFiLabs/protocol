The currency factory: the checks on a new currency, the seed it reports and what a creation records.

Bounds:
- Loops run at most 3 times; some runs set 1 instead.

Folders:
- `setup/`: the setup of the factory's scene: its base and the creation of NGN from the client's config.

Files:
- `ViFiFactory_create_currency_lock.spec`: createCurrency's lock ceiling, on the function and on its replayed checks.
- `ViFiFactory_create_currency_ngn_point.spec`: the rate source and the hook a completed creation of NGN took from the
  client's config.
- `ViFiFactory_create_currency_ngn_point_amplification_run.spec`: runs the amplification rule and its reach.
- `ViFiFactory_create_currency_ngn_point_gate_checks.spec`: a completed creation at the NGN point found the gate fresh
  and bound.
- `ViFiFactory_create_currency_ngn_point_gate_checks_genesis_rate_run.spec`: runs the gate's checks at NGN's creation,
  the gate serving the config's rate.
- `ViFiFactory_create_currency_ngn_point_gate_refused.spec`: with the client's config, NGN's creation never completes
  when it names another rate source.
- `ViFiFactory_create_currency_ngn_point_genesis_rate_run.spec`: runs the id rule and the reach, the gate serving the
  NGN config's rate.
- `ViFiFactory_create_currency_ngn_point_refused_replay.spec`: when NGN's creation is refused, on a line for line replay
  of its checks.
- `ViFiFactory_ngn_code_hash_point.spec`: whether NGN's admission reads its VARQ hook's code, from one start.
- `ViFiFactory_properties.spec`: a seed's fiat follows the record, and its rwaFiat is that fiat rounded up, which can
  land above it.
