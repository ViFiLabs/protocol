Run settings: the rate path: reading a proof, storing its rate and judging it.

Folders:
- `OracleGate/`: run settings: the gate that judges each print by the currency's band, budget and age, and serves the
  rate it accepts.
- `OracleGate_LinkedOracleZk/`: run settings: the gate run together with the real OracleZk that publishes to it.
- `OracleZk/`: run settings: the proof store: what a proof request binds, when a publication is refused and how a stored
  rate changes.
- `ReclaimProofUtils/`: run settings: the proof reader: which URL prefixes it admits, and which rate and date texts it
  reads.
