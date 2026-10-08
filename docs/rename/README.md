# Renaming inputs

Evidence for the codebase-wide function renaming, committed because `.superpowers/` is
git-excluded and this is the input to work not yet done.

- `mv-a.md`, `mv-b.md` — every function in `src/MetaVifi.sol`, described
- `periphery.md` — `SSAMMHook`, `ViFiRouter`, `ViFiFactory`
- `leaf.md` — adapters, tokens, math libraries
- `audit-mv.md`, `audit-rest.md` — the redundancy audit that preceded M9's collapse

Measured at `479223c` (M9 start). The tree has since moved: 129 first-party functions became
**134**, because extracting a helper creates a function. M9's new helpers are not in these tables.

**28 layer pairs** whose names hide what distinguishes them are recorded across the four tables.
The 28th — `BaseAYCAdapter.{deposit, withdrawExact, valuationInUSDC}` against
`{_deploy, _withdraw, _grossValueUSD}` — is the one a line scan misses, its marker wrapping
across two lines.

## Roadmap (user-set, 2026-09-09)

1. **Naming** — all 134 functions, reverse-chronological, reviewed in batches
2. **Library extraction** — for bytecode budget, now that M9 bought only +192 B of margin
3. **The R-location question** — `_assertRLocation` asserts `S_R = X_R + Z_R` while `SplitLeg`
   is a plain ERC20 with open `transfer`. `univifi` hit this and amended to
   `S_R = X_R + Z_R + R_ext` (`univifi/AUDIT.md:105`). Enforce or amend; either changes code.
4. **Testnet deployment**
