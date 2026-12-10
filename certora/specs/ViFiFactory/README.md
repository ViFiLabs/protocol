# The currency factory

The factory checks a new currency's parameters and hooks, opens its pools and records it, and reports the seed its
genesis takes. These rules state how a seed's fiat and rwaFiat follow the currency's record, that creating a
currency refuses an ssAMM hook whose commitment lock is above 90 days, and, at the NGN deployment's point, which rate
source and hook a completed creation took.

- `ViFiFactory_properties.spec`: a seed's fiat follows the record, and its rwaFiat is that fiat rounded up, which can land above it.
- `ViFiFactory_create_currency_lock.spec`: creating a currency refuses a hook whose commitment lock is above 90 days; its checks, replayed, stop it before reading the amplification and let 90 days past the lock check.
- `ViFiFactory_create_currency_ngn_point.spec`: at the NGN point, a completed creation took the OracleGate as its rate source and a hook of the signed amplification; a creation can return.
- `ViFiFactory_create_currency_ngn_point_run.spec`: runs those two admission rules and the reach; each conf runs its own group of them.
- `ViFiFactory_create_currency_ngn_point_genesis_rate_run.spec`: the rate-source rule and its reach, the gate serving the NGN config's rate.
- `ViFiFactory_create_currency_ngn_point_id_genesis_rate_run.spec`: with the gate serving the genesis rate, a completed creation returns the hash of its name as its id; a creation can return.
- `ViFiFactory_create_currency_ngn_point_gate_refused.spec`: at the NGN point, a creation that names another rate source never completes.
- `ViFiFactory_create_currency_ngn_point_gate_checks.spec`: at the NGN point, with the gate's own checks, a completed creation found the gate fresh and bound; a creation can return.
- `ViFiFactory_create_currency_ngn_point_gate_checks_genesis_rate_run.spec`: the same pair, the gate serving the NGN config's rate.
- `ViFiFactory_create_currency_ngn_point_refused_replay.spec`: at the NGN point, the external function's checks, replayed, refuse a hook of another amplification and can pass.
- `ViFiFactory_create_currency_code_hash.spec`: at the NGN point, whether a completed creation read the VARQ hook's code hash.
- `ViFiFactory_create_currency_code_hash_genesis_rate_run.spec`: at the NGN config's genesis rate, a completed creation read the VARQ hook's code hash and the signed amplification; a creation can return where those reads are marked.
