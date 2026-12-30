# Formal verification documents

The documents that go with the formal verification in [`certora/`](../certora/VIFI-FV.md):

- [`DEVELOPER-GUIDE.md`](./DEVELOPER-GUIDE.md): what formal verification is, how this one is set up, and how to read
  its results and run it.
- [`INITIAL-INVARIANTS.md`](./INITIAL-INVARIANTS.md): the initial invariants, as the audit report's executive summary
  lists them.
- [`AUDITORS-INVARIANTS.md`](./AUDITORS-INVARIANTS.md): the auditors' invariants, the list written during the audit.

### How to read the invariant documents

Each document lists its invariants by area, in plain words, and shows which of them this verification covers. The
initial invariants give the coverage in their last column, FV. The auditors' invariants give it in an FV line under
each invariant. They are shown without their source and status notes. Those stay with the audit team.

The badges in `AUDITORS-INVARIANTS.md` and `INITIAL-INVARIANTS.md` show Cyfrin's results on `09b858ed` plus
`d4043c17`. Models and specs changed after that have no prover verdict.

- **<img src="../certora/assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16">**: the linked rule in `certora/specs/` is proved on this code. An invariant with these marks and no ◐ is
  covered in full by its linked rules.
- **◐**: the linked rules cover a part of the invariant; the note under it says which part.
- **<img src="../certora/assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16">**: the linked rule failed before the fix and is proved on this code. The note names the issue in
  `certora/VIFI-FV.md`, whose entry says how far the confirmation goes.
- **<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">**: the linked rule fails on this code. The note names the issue in `certora/VIFI-FV.md`, whose entry says
  whether the client accepted it.
- **-**: the invariant is not covered here; the note says why.
