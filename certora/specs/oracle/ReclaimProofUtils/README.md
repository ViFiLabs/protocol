The proof reader: which URL prefixes it admits, and which rate and date texts it reads.

Bounds:
- Loops run at most 3 times; some runs set 12, 24 or 32 instead.

Folders:
- `setup/`: the setup of the proof reader's scene: a harness and its helpers for each function.

Files:
- `ReclaimProofUtils_properties.spec`: the URL prefix check refuses short, non-https, unclosed or unsafe prefixes
  without reverting, and admits some.
- `ReclaimProofUtils_properties_empty_prefix.spec`: the prefix match and the URL check both refuse an empty prefix,
  without reverting.
- `ReclaimProofUtils_properties_parse_date.spec`: the source date reader returns a day's 00:00 UTC from 1970 to 9999 for
  any text it accepts.
- `ReclaimProofUtils_properties_parse_rate.spec`: the rates the parser returns, up to three digits read exactly, and the
  stray bytes it refuses.
- `ReclaimProofUtils_properties_parse_rate_grammar.spec`: the rate parser's grammar: tenths after a dot, and the dots
  and comma groups it refuses.
- `ReclaimProofUtils_properties_starts_with.spec`: the prefix match refuses a value differing below both lengths, and
  accepts a nonempty value against itself.
- `ReclaimProofUtils_properties_starts_with_lengths.spec`: startsWith accepts a longer value with the prefix and refuses
  a shorter one.
