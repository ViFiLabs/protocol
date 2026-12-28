Run settings: the currency factory: the checks on a new currency, the seed it reports and what a creation records.

Files:
- `create_currency_lock.conf`: the commitment lock ceiling of createCurrency and of its replayed checks.
- `create_currency_ngn_point_amplification.conf`: a completed creation's hook amplification at the NGN point and its
  reach, the gate serving the genesis rate.
- `create_currency_ngn_point_gate_checks_genesis_rate.conf`: the gate fresh and bound at a completed creation, serving
  the config's genesis rate.
- `create_currency_ngn_point_gate_refused.conf`: a creation at the NGN deployment's point naming another rate source
  never completes.
- `create_currency_ngn_point_genesis_rate.conf`: the id a completed creation returns at the NGN point and its reach, the
  gate serving the config's genesis rate.
- `create_currency_ngn_point_refused_replay.conf`: an NGN point creation on a hook of another amplification never
  completes, its checks replayed.
- `ngn_code_hash_point.conf`: from one start: whether NGN's creation reads its VARQ hook's code hash.
- `properties.conf`: a seed's fiat follows the record, and its rwaFiat is that fiat rounded up, which can land above it.
