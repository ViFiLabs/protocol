"""Print or check one digest over the build of every contract a deployment creates.

The deploy and the verifier both trust out/. A poisoned compiler or a tampered out/ on the operator's machine
gives a build that verifies against itself. The merge gate builds the release tag on a clean machine and
prints this digest, and the operator passes that value back, so the two builds must agree.
"""

import argparse
import hashlib
import json
import sys
from pathlib import Path

from verify_deployment import ADAPTER_BUILDS, CONTRACTS, LIBRARIES, MAINNET_CHAIN_ID, find_artifact, masked

# The adapter builds come from the verifier, so a venue adapter it accepts is always in the digest.
DEPLOYED = LIBRARIES + CONTRACTS + ADAPTER_BUILDS + ("HookBeacon", "ssAMMHook", "VARQHook", "ViFiLens")


def digest(root):
    h = hashlib.sha256()
    for name in sorted(DEPLOYED):
        artifact = find_artifact(root, name)
        objects = [masked(artifact["bytecode"]["object"]), masked(artifact["deployedBytecode"]["object"])]
        h.update(json.dumps([name, *objects]).encode())
    return h.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chain-id", type=int, default=0)
    parser.add_argument("--expect", default="", help="the digest the merge gate printed for the release commit")
    parser.add_argument("--root", default=str(Path(__file__).resolve().parents[1]))
    args = parser.parse_args()
    try:
        actual = digest(args.root)
    except (ValueError, KeyError, OSError) as error:
        parser.exit(1, f"error: {error}\n")
    if not args.expect:
        if args.chain_id == MAINNET_CHAIN_ID:
            parser.exit(1, "error: Base mainnet needs BUILD_DIGEST, the digest the merge gate printed\n")
        print(f"build digest: {actual}")
        return 0
    if actual != args.expect.lower():
        parser.exit(1, f"error: this build is {actual}, the merge gate built {args.expect}\n")
    print("build digest matches the merge gate")
    return 0


if __name__ == "__main__":
    sys.exit(main())
