"""Check the LP vault against the committed broadcast record before funding."""

import argparse
import json
import re
import subprocess
from pathlib import Path

ADDRESS = re.compile(r"0x[0-9a-fA-F]{40}\Z")


def address(value):
    if not isinstance(value, str) or not ADDRESS.fullmatch(value) or int(value, 16) == 0:
        raise ValueError("invalid or zero deployment address")
    return value.lower()


def name(tx):
    """The contract's name, without the source path forge may write ahead of it (`VifiUSDC.sol\\VifiUSDC`)."""
    return re.split(r"[\\/:]", tx.get("contractName") or "")[-1]


def bound(record, core, vault):
    """True when the record holds a successful `setVault(vault)` call on the core. It is write-once."""
    receipts = {item["transactionHash"]: item for item in record.get("receipts", [])}
    for tx in record["transactions"]:
        if (tx.get("function") or "").startswith("setVault(") and address(tx["contractAddress"]) == core \
                and [address(arg) for arg in tx.get("arguments") or []] == [vault]:
            receipt = receipts.get(tx.get("hash"))
            if receipt and int(receipt["status"], 0) == 1:
                return True
    return False


def deployment(record, supplied, chain):
    """Return the recorded vault, core, and asset. Refuse old or ambiguous records."""
    candidates = [tx for tx in record["transactions"]
                  if name(tx) == "VifiUSDC" and tx.get("transactionType") in {"CREATE", "CREATE2"}]
    if len(candidates) != 1:
        raise ValueError("record must contain exactly one VifiUSDC deployment; deploy the new vault first")
    tx = candidates[0]
    vault = address(tx["contractAddress"])
    if address(supplied) != vault:
        raise ValueError("LP_VAULT does not match the committed deployment record")
    tx_chain = tx["transaction"]["chainId"]
    actual = int(tx_chain, 0) if isinstance(tx_chain, str) else int(tx_chain)
    if actual != chain:
        raise ValueError("deployment record belongs to another chain")
    core, asset = map(address, tx["arguments"][:2])
    cores = [address(item["contractAddress"]) for item in record["transactions"]
             if name(item) == "MetaVifi" and item.get("transactionType") in {"CREATE", "CREATE2"}]
    if cores != [core]:
        raise ValueError("vault constructor does not name the recorded MetaVifi")
    if not bound(record, core, vault):
        raise ValueError("record has no successful setVault for this vault")
    return vault, core, asset


def verify(record, supplied, chain, call):
    vault, core, asset = deployment(record, supplied, chain)
    if int(call("chain-id")) != chain:
        raise ValueError("RPC chain does not match CHAIN_ID")
    if address(call("call", vault, "asset()(address)")) != asset:
        raise ValueError("LP vault asset does not match its deployment")
    if address(call("call", core, "usdc()(address)")) != asset:
        raise ValueError("core asset does not match the LP vault")
    for target in (core, vault, asset):
        if call("code", target) in {"", "0x", "0x0"}:
            raise ValueError("deployment dependency has no code")
    return vault


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vault", required=True)
    parser.add_argument("--chain", type=int, required=True)
    parser.add_argument("--cast", default="cast")
    parser.add_argument("--rpc", required=True)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    path = f"broadcast/DeployVifi.s.sol/{args.chain}/run-latest.json"
    try:
        # Read HEAD, so an edited or untracked file cannot authorize a transfer.
        raw = subprocess.run(["git", "show", f"HEAD:{path}"], cwd=root,
                             check=True, capture_output=True, text=True).stdout

        def call(*parts):
            return subprocess.run([args.cast, *parts, "--rpc-url", args.rpc], check=True,
                                  capture_output=True, text=True).stdout.strip()

        vault = verify(json.loads(raw), args.vault, args.chain, call)
        print(f"verified LP vault: {vault}")
    except (ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
        # Do not print subprocess arguments or RPC credentials.
        detail = str(error) if not isinstance(error, subprocess.CalledProcessError) else "record or chain read failed"
        parser.exit(1, f"error: {detail}\n")


if __name__ == "__main__":
    main()
