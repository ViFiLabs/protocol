"""Collapse the per-script broadcast records for one chain into a single,
frontend-facing deployment manifest.

`broadcast/<Script>.s.sol/<chainId>/run-latest.json` stays the committed audit
record (full tx trace, calldata, receipts) - this script never writes there.
It only reads the deploy scripts' records for the given chain (individual or
combined-system, whichever ran most recently per contract) and writes
`deployments/<chainId>.json`, the one clean address list downstream
integrators (frontend, other services) actually want.
"""

from pathlib import Path
import json
import sys


REPO_ROOT = Path(__file__).resolve().parents[1]
BROADCAST_ROOT = REPO_ROOT / "broadcast"
MANIFEST_DIR = REPO_ROOT / "deployments"

# One entry per deployable and the contract name its CREATE transaction is
# tagged with.
CONTRACTS = {
    "core": "ViFiCore",
    "router": "ViFiRouter",
    "lens": "ViFiLens",
}

# Every script whose broadcast record can contain one of the CREATEs above:
# the three single-contract scripts, and the combined system script. A
# contract can be (re)deployed through either path, so all are checked and
# the most recent run wins.
DEPLOY_SCRIPTS = [
    "DeployViFiCore.s.sol",
    "DeployViFiRouter.s.sol",
    "DeployViFiLens.s.sol",
    "DeployViFiSystem.s.sol",
]

CHAIN_NAMES = {
    8453: "base",
    84532: "base-sepolia",
    31337: "anvil",
}

# Periphery contracts take the ViFiCore they bind to as a constructor argument
# (see src/ViFiRouter.sol / src/ViFiLens.sol) - this is that argument's index
# in the CREATE tx's recorded `arguments`. Used to catch a manifest that pairs
# a freshly redeployed Core with an older Router/Lens still bound to the
# previous one: each periphery contract's `i_core` is immutable, set once at
# construction, so picking the newest address independently per contract can
# silently produce a set that does not actually work together on-chain.
PERIPHERY_CORE_ARG_INDEX = {"router": 0, "lens": 0}


def _read_contract_record(contract_name, chain_id):
    """Return (address, arguments) for the CREATE transaction of
    `contract_name` on this chain from whichever deploy script's
    run-latest.json is most recent, or (None, None) if no script has
    broadcast it here."""
    latest_timestamp = None
    latest_address = None
    latest_arguments = None

    for script_dir_name in DEPLOY_SCRIPTS:
        run_latest = BROADCAST_ROOT / script_dir_name / str(chain_id) / "run-latest.json"
        if not run_latest.is_file():
            continue

        record = json.loads(run_latest.read_text(encoding="utf-8"))
        timestamp = record.get("timestamp", 0)
        for tx in record.get("transactions", []):
            if tx.get("transactionType") == "CREATE" and tx.get("contractName") == contract_name:
                if latest_timestamp is None or timestamp > latest_timestamp:
                    latest_timestamp = timestamp
                    latest_address = tx.get("contractAddress")
                    latest_arguments = tx.get("arguments") or []

    return latest_address, latest_arguments


def main():
    if len(sys.argv) != 2:
        print("usage: export_deployment_manifest.py <chainId>")
        return 1

    chain_id = int(sys.argv[1])
    manifest = {"chainId": chain_id, "network": CHAIN_NAMES.get(chain_id, str(chain_id))}

    core_address, _ = _read_contract_record(CONTRACTS["core"], chain_id)
    manifest["core"] = core_address

    missing = []
    if core_address is None:
        missing.append(CONTRACTS["core"])

    for key, contract_name in CONTRACTS.items():
        if key == "core":
            continue

        address, arguments = _read_contract_record(contract_name, chain_id)
        if address is None:
            manifest[key] = None
            missing.append(contract_name)
            continue

        arg_index = PERIPHERY_CORE_ARG_INDEX[key]
        bound_core = arguments[arg_index] if len(arguments) > arg_index else None
        if core_address is not None and bound_core is not None and bound_core.lower() != core_address.lower():
            print(
                f"warning: {contract_name} at {address} is bound to core {bound_core}, "
                f"not the most recently deployed core {core_address} - excluding from manifest "
                f"(core was likely redeployed after {contract_name}; redeploy {contract_name} "
                "against the new core before exporting)"
            )
            manifest[key] = None
            missing.append(f"{contract_name} (stale core binding)")
            continue

        manifest[key] = address

    MANIFEST_DIR.mkdir(parents=True, exist_ok=True)
    manifest_path = MANIFEST_DIR / f"{chain_id}.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    print(f"manifest:   {manifest_path.relative_to(REPO_ROOT).as_posix()}")
    if missing:
        print(f"warning: not yet deployed on chain {chain_id}: {', '.join(missing)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
