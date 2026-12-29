Run settings: the proof reader: which URL prefixes it admits, and which rate and date texts it reads.

Files:
- `properties.conf`: the URL prefix check's grammar, one class a rule, prefixes up to 32 bytes.
- `properties_banned_bytes.conf`: every byte the URL grammar bans past the scheme, in one rule.
- `properties_banned_bytes_grammar_copy.conf`: every banned byte past the scheme on the patched copy.
- `properties_empty_prefix.conf`: startsWith and the URL prefix check on an empty prefix the helper builds.
- `properties_grammar_copy.conf`: the nine grammar rules past the scheme on the patched copy.
- `properties_parse_date.conf`: the source date reader returns a midnight from 1970 to 9999, both formats.
- `properties_parse_rate.conf`: parseRate's range, its digits and its stray bytes, texts up to 24 bytes.
- `properties_parse_rate_comma_after_dot.conf`: parseRate refuses a comma after the dot, texts up to 24 bytes.
- `properties_parse_rate_grammar.conf`: parseRate's dot, comma groups, decimal cap and fraction, texts up to 24 bytes.
- `properties_reach.conf`: the admitted reach, its witness read with precise bytemaps.
- `properties_reach_configured.conf`: a configured prefix under 32 bytes admitted, read with precise bytemaps.
- `properties_scheme.conf`: the https start rule on the patched copy, its scheme test one masked word.
- `properties_starts_with.conf`: startsWith's byte compare, strings up to 32 bytes.
- `properties_starts_with_accepts.conf`: startsWith accepts a value as its own prefix, strings up to 32 bytes.
- `properties_starts_with_lengths.conf`: startsWith on a longer value carrying the prefix and on a shorter value,
  strings up to 32 bytes.
