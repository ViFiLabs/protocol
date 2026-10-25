"""Print the hashes a Safe signer must see on the device before signing a Transaction Builder batch.

A compromised Safe app can show the right batch and send another transaction to the device. This builds the
transaction the batch becomes in the Safe app from the batch file alone, so each signer can compare its hashes.
"""

import argparse
import json
import subprocess
import sys
from pathlib import Path

DOMAIN_TYPEHASH = "47e79534a245952e8b16893a336b85a3d9ea9fa8c573f3d803afb92a79469218"
SAFE_TX_TYPEHASH = "bb8310d486368db6bd6f849402fdd73ad53d316b5a4b2644ad6efe0f941286d8"
# The Safe app sends a batch of two or more calls as one DELEGATECALL to the official MultiSendCallOnly for the
# Safe's version (safe-deployments). That contract refuses an inner delegatecall. 1.3.0 has two deployments.
MULTISEND_CALL_ONLY = {
    "1.3.0": ("0x40A2aCCbd92BCA938b02010E17A5b8929b49130D", "0xA1dabEF33b3B82c7814B6D82A79e50F4AC44102B"),
    "1.4.1": ("0x9641d764fc13c8B624c04430C7356C1C7C8102e2",),
    "1.5.0": ("0xA83c336B20401Af773B6219BA5027174338D1836",),
}
MULTISEND_SELECTOR = "8d80ff0a"


def word(value):
    return format(value, "064x")


def address_word(value):
    return value[2:].lower().rjust(64, "0")


def keccak(cast, data_hex):
    """keccak256 of the bytes, through cast. The data goes on stdin, so a large batch fits."""
    result = subprocess.run([cast, "keccak"], input="0x" + data_hex, capture_output=True, text=True, check=True)
    return result.stdout.strip()[2:]


def read_batch(path):
    batch = json.loads(Path(path).read_text(encoding="utf-8"))
    calls = [(tx["to"], int(tx["value"]), tx["data"][2:] if tx["data"] else "") for tx in batch["transactions"]]
    if not calls:
        raise ValueError("the batch has no transactions")
    return int(batch["chainId"]), batch["meta"]["createdFromSafeAddress"], calls


def safe_transaction(calls, multisend):
    """(to, value, data, operation) for the batch: one call goes as itself, more go through MultiSendCallOnly."""
    if len(calls) == 1:
        to, value, data = calls[0]
        return to, value, data, 0
    packed = "".join("00" + address_word(to)[24:] + word(value) + word(len(data) // 2) + data
                     for to, value, data in calls)
    padding = "0" * (-len(packed) % 64)
    return multisend, 0, MULTISEND_SELECTOR + word(32) + word(len(packed) // 2) + packed + padding, 1


def hashes(cast, chain, safe, transaction, nonce):
    """(domain hash, message hash, safeTxHash), the three values a hardware wallet can show."""
    to, value, data, operation = transaction
    domain = keccak(cast, DOMAIN_TYPEHASH + word(chain) + address_word(safe))
    # safeTxGas, baseGas and gasPrice are 0, and gasToken and refundReceiver are the zero address.
    zero_address = "0x" + "0" * 40
    message = keccak(cast, SAFE_TX_TYPEHASH + address_word(to) + word(value) + keccak(cast, data) + word(operation)
                     + word(0) * 3 + address_word(zero_address) * 2 + word(nonce))
    return "0x" + domain, "0x" + message, "0x" + keccak(cast, "1901" + domain + message)


def safe_version(cast, rpc, safe, chain):
    def run(*parts):
        try:
            return subprocess.run([cast, *parts, "--rpc-url", rpc], capture_output=True, text=True,
                                  check=True).stdout.strip()
        except (subprocess.CalledProcessError, OSError):
            raise ValueError(f"chain read failed: cast {parts[0]}") from None

    if int(run("chain-id")) != chain:
        raise ValueError("RPC chain does not match the batch chain")
    version = run("call", safe, "VERSION()(string)").strip('"')
    if version not in MULTISEND_CALL_ONLY:
        raise ValueError(f"Safe version {version} has no known MultiSendCallOnly in this tool")
    return version


def report(cast, chain, safe, calls, nonce, version):
    lines = [f"Safe {safe} on chain {chain}, version {version}, nonce {nonce}", f"{len(calls)} call(s):"]
    for i, (to, value, data) in enumerate(calls, 1):
        lines.append(f"  {i}. to {to} value {value} selector 0x{data[:8]} ({len(data) // 2} bytes)")
    candidates = MULTISEND_CALL_ONLY[version] if len(calls) > 1 else (None,)
    for multisend in candidates:
        transaction = safe_transaction(calls, multisend)
        domain, message, safe_tx_hash = hashes(cast, chain, safe, transaction, nonce)
        kind = f"DELEGATECALL to MultiSendCallOnly {multisend}" if multisend else f"CALL to {transaction[0]}"
        lines += ["", kind, f"  domain hash:  {domain}", f"  message hash: {message}", f"  safeTxHash:   {safe_tx_hash}"]
    lines += ["", "Compare these with the device before you sign. If one value differs, do not sign."]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--batch", required=True)
    parser.add_argument("--nonce", type=int, required=True)
    parser.add_argument("--cast", default="cast")
    parser.add_argument("--rpc", required=True)
    args = parser.parse_args()
    try:
        chain, safe, calls = read_batch(args.batch)
        print(report(args.cast, chain, safe, calls, args.nonce, safe_version(args.cast, args.rpc, safe, chain)))
    except (ValueError, KeyError, TypeError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"error: {error}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
