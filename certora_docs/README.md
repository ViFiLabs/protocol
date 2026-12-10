# Formal verification documents

The documents that go with the formal verification in [`certora/`](../certora/VIFI-FV.md):

- [`DEVELOPER-GUIDE.md`](./DEVELOPER-GUIDE.md): what formal verification is, how this one is set up, and how to read
  its results and run it.
- [`INITIAL-INVARIANTS.md`](./INITIAL-INVARIANTS.md): the initial invariants, as the audit report's executive summary
  lists them.
- [`AUDITORS-INVARIANTS.md`](./AUDITORS-INVARIANTS.md): the auditors' invariants, the list written during the audit.

### How to read the invariant documents

Each document shows which invariants this verification covers in full. It lists its invariants by area, in plain
words. The initial invariants give the coverage in their last column, FV. The auditors' invariants give it in an FV
line under each invariant. They are shown without their source and status notes. Those stay with the audit team.

- **<img src="../certora/assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16">**: each mark links to one rule in `certora/specs/`. An invariant with <img src="../certora/assets/status/proved.svg" alt="✅" title="Proved" width="16" height="16"> marks is covered in full by those
  rules. Each of them is proved.
- **◐**: each mark links to one rule in `certora/specs/`; the linked rules prove a part of the invariant, and the rest
  is not proved here.
- **<img src="../certora/assets/status/violation-fixed.svg" alt="✖️" title="Violation fixed" width="16" height="16">**: a rule in `certora/specs/` failed on the audited code and is proved on the fixed code: the fix closes the
  violation; the mark links the rule, and the note names the issue in `certora/VIFI-FV.md`, whose entry states the limit
  of the confirmation where it has one.
- **<img src="../certora/assets/status/violation.svg" alt="❌" title="Violation" width="16" height="16">**: a rule in `certora/specs/` shows the invariant does not hold on the audited code, and the page does not show it
  closed on the fixed code: the rule still fails there, has no verdict there (timed out or reserved), the issue it
  names is not confirmed fixed, or the behaviour is by design and stays; the mark links the rule,
  the note names the issue in `certora/VIFI-FV.md` or says «by design».
- **<img src="../certora/assets/status/in-work.svg" alt="🕓" title="Reserved" width="16" height="16">**: reserved: the invariant's rule is not written or not decided on the fixed code within this engagement; it stays available for a future engagement.
- **-**: the invariant is not covered here: «not implemented yet» where a rule could state it and none does yet;
  otherwise no rule can state it.
