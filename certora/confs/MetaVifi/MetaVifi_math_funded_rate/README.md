Run settings: the funded rate of an expansion or a mint: its cap, its floor and its subsidy.

Files:
- `math_slice_funded_r_restated.conf`: the library's fundedR issues what its summary returns.
- `math_slice_funded_rate_cap.conf`: a mint's redemption leg against its dollars times the funding rate and the oracle
  rate.
- `math_slice_funded_rate_oracle_bound_admitted.conf`: a mint from below the oracle rate holds the protocol rate, the
  arguments as the core passes them.
- `math_slice_funded_rate_subsidy_bound_admitted.conf`: a mint from above the oracle rate issues no more RT than holds
  it, its arguments as called.
