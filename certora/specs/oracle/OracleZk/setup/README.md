The setup of the proof store's scene: its base, its date and prefix readers and its helpers.

Files:
- `OracleZk_base.spec`: the proof store's base: its contract alias, constants and bounds.
- `OracleZk_cvl.spec`: OracleZk for the scenes that do not compile it.
- `OracleZk_date_parser.spec`: ReclaimProofUtils.parseDate, the reader of a proof's source date: free per call within
  its range.
- `OracleZk_date_policy_definitions.spec`: the stored date policy the dated publication rules start from.
- `OracleZk_decoded_properties_definitions.spec`: the contract alias of the OracleZk decoded properties spec.
- `OracleZk_definitions.spec`: the OracleZk valid state spec's helpers.
- `OracleZk_parser.spec`: ReclaimProofUtils, OracleZk's proof readers and rate parser: free per call within their
  code (rates 1 to 2^128 - 1).
- `OracleZk_prefix_bytes_definitions.spec`: the contract alias and entries of the OracleZk prefix bytes spec.
- `OracleZk_prefix_other_currency_words_definitions.spec`: the contract alias and entry of the spec on another
  currency's prefix words.
- `OracleZk_properties_definitions.spec`: the contract alias of the OracleZk properties spec.
- `OracleZk_solo.spec`: OracleZk on its own: the gate it publishes to is the OracleGate model.
