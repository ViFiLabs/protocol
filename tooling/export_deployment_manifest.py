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


def _read_contract_address(contract_name, chain_id):
    """Return the CREATE address for `contract_name` on this chain from
    whichever deploy script's run-latest.json is most recent, or None if no
    script has broadcast it here."""
    latest_timestamp = None
    latest_address = None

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

    return latest_address


def main():
    if len(sys.argv) != 2:
        print("usage: export_deployment_manifest.py <chainId>")
        return 1

    chain_id = int(sys.argv[1])
    manifest = {"chainId": chain_id, "network": CHAIN_NAMES.get(chain_id, str(chain_id))}

    missing = []
    for key, contract_name in CONTRACTS.items():
        address = _read_contract_address(contract_name, chain_id)
        manifest[key] = address
        if address is None:
            missing.append(contract_name)

    MANIFEST_DIR.mkdir(parents=True, exist_ok=True)
    manifest_path = MANIFEST_DIR / f"{chain_id}.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    print(f"manifest:   {manifest_path.relative_to(REPO_ROOT).as_posix()}")
    if missing:
        print(f"warning: not yet deployed on chain {chain_id}: {', '.join(missing)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
