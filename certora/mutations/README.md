Planted bugs: each file is a source, or a checked copy of one, with one fault that a rule should catch. Only the mutants a rule caught have a file here; the report's table also counts those not caught.

Folders:
- `ERC4626Adapter/`: faults in the ERC-4626 venue adapter.
- `MetaVifi/`: faults in the core and its libraries.
- `OracleGate/`: faults in the gate that judges each price.
- `OracleZk/`: faults in the proof store and its proof reader.
- `SusdsAdapter/`: faults in the sUSDS venue adapter.
- `VifiGovernance/`: faults in the governance contract.
- `VifiKeeper/`: faults in the keeper.
- `VifiUSDC/`: faults in the USDC vault.
- `ssAMMHook/`: faults in the stable pool's hook and its curve.

Files:
- `run_mutation.sh`: runs one mutant: puts it over its source, runs its rules and restores the source.
