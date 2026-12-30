# Formal Verification Report: ViFi

- Author: [AlexZoid](https://x.com/alexzoid) ([Cyfrin](https://x.com/cyfrin) private formal verification engagement)

| Report | Commit | Prover | Date | Properties | Proved | Timeout | In progress | Violations | Mutations | Mutants | Killed | Survived |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| [VIFI](./VIFI-FV.md) | `09b858ed` plus the fix `d4043c17` | 8.21.0, 8.22.0 | December 29th, 2026 | 2257 | 1594 | 353 | 266 | 0 | [93](./VIFI-FV.md#mutation-testing) | 105 | 98 | 7 |

Files and folders:
- `assets/`: The pictures the report shows.
- `confs/`: The run settings: one folder per scene, as under `specs/`, and one file per run.
- `harnesses/`: The Solidity the scenes compile beside the protocol: harnesses, stand-ins, and checked copies of its code.
- `munged/`: Patched copies of four client files, compiled in their place where a run needs the change.
- `mutations/`: Planted bugs: each file is a source, or a checked copy of one, with one fault that a rule should catch. Only the mutants a rule caught have a file here; the report's table also counts those not caught.
- `specs/`: The specifications: one folder per scene, with the models and summaries the scenes share.
