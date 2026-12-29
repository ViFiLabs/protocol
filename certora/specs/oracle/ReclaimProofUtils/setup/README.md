The setup of the proof reader's scene: a harness and its helpers for each function.

Files:
- `ReclaimProofUtils_definitions.spec`: the text "https://" as one number, as the URL prefix check compares it.
- `ReclaimProofUtils_properties_definitions.spec`: the URL prefix check's harness entries, and the https scheme as a
  number.
- `ReclaimProofUtils_properties_empty_prefix_definitions.spec`: the harness entries that hand the check an empty prefix.
- `ReclaimProofUtils_properties_parse_date_definitions.spec`: the date reader's harness entry and its year range.
- `ReclaimProofUtils_properties_parse_rate_definitions.spec`: the rate parser's harness entry, and what counts as a
  digit.
- `ReclaimProofUtils_properties_starts_with_definitions.spec`: startsWith's harness entries and the bytes they return.
- `ReclaimProofUtils_properties_starts_with_lengths_definitions.spec`: startsWith's harness entries for values longer or
  shorter than the prefix.
