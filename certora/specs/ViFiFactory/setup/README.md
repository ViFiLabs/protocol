The setup of the factory's scene: its base and the creation of NGN from the client's config.

Files:
- `ViFiFactory_base.spec`: the factory's base: the core's record as its neighbour, and the hook's fixed scales.
- `ViFiFactory_create_currency_ngn_point_definitions.spec`: the creation of NGN from the client's config, with its gate
  and the hooks' answers.
- `ViFiFactory_create_currency_ngn_point_gate_checks_definitions.spec`: NGN's creation from the client's config, the
  gate's own code answering its two reads.
- `ViFiFactory_ngn_code_hash_point_definitions.spec`: NGN's own admission on a freshly deployed factory, with code hash
  reads marked.
