The setup of the gate run together with its OracleZk.

Files:
- `OracleGate_LinkedOracleZk_base.spec`: the scene's base: both contracts as code, and the functions its rules run.
- `OracleGate_LinkedOracleZk_definitions.spec`: the valid state spec's helpers.
- `OracleGate_LinkedOracleZk_pending_row_admitted_definitions.spec`: the gate's pending row as poke and resetAnchor
  write it and _clearPending clears it.
- `OracleGate_LinkedOracleZk_properties_gate_floor_facts_definitions.spec`: the gate's four facts as the gate floor's
  twins read them in the joint scene.
