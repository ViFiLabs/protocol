"""Check a new core logic contract against the live proxy before its upgrade is queued, and again before it runs.

The core refuses a logic contract built with another upgrader, but only at the execute, after the delay. It accepts one
built with another governance, USDC, PoolManager or limit. This reads those values and the upgrader from the deployed
logic contract and compares them with the proxy and with config.toml. It compares the logic contract and its
eight libraries with the build of this checkout, so build the release tag first (make compile). It also compares the
live role table with the one VifiGovernance.sol of this checkout compiles.
"""

import argparse
import sys
from pathlib import Path

from verify_deployment import (
    IMPLEMENTATION_SLOT, LIBRARIES, LOG_QUERY_SIZE, MAINNET_CHAIN_ID, MIN_MAINNET_UPGRADE_DELAY, address, chain_reader,
    check_code, check_core_limits, check_immutable_addresses, check_role_table, read_table, section,
)


def library_addresses(pairs):
    """Name=0xaddress for each of the eight libraries, as the new logic contract was linked."""
    found = {}
    for pair in pairs:
        name, separator, where = pair.partition("=")
        if not separator or name not in LIBRARIES or name in found:
            raise ValueError(f"--library takes each of {', '.join(LIBRARIES)} once, as Name=0xaddress: got {pair!r}")
        found[name] = address(where)
    missing = [name for name in LIBRARIES if name not in found]
    if missing:
        raise ValueError(f"pass --library for {', '.join(missing)}")
    return found


def read_address(cast, where, getter):
    return address(cast.call(where, f"{getter}()(address)")[0])


def check_getters(cast, proxy, logic, upgrader, errors):
    """The addresses the new logic holds against the ones the proxy runs with today."""
    for getter in ("governance", "usdc", "poolManager"):
        live, new = read_address(cast, proxy, getter), read_address(cast, logic, getter)
        if new != live:
            errors.append(f"the new logic's {getter}() is {new}, the proxy's is {live}")
    new = read_address(cast, logic, "upgrader")
    if new == upgrader:
        return
    if new == read_address(cast, proxy, "upgrader"):
        errors.append(f"the new logic's upgrader() is still {new}, not {upgrader}: this upgrade would not move it")
    else:
        errors.append(f"the new logic's upgrader() is {new}, expected {upgrader}: a core with the upgrader check "
                      f"refuses it at the execute, and a core without the check hands {new} the upgrades")


def check_immutables(cast, root, proxy, logic, upgrader, errors):
    """The new logic holds no address as an immutable other than these four and its own."""
    expected = {read_address(cast, proxy, getter) for getter in ("governance", "usdc", "poolManager")}
    check_immutable_addresses(cast, root, "MetaVifi", logic, expected | {upgrader, logic}, errors)


def check_new_upgrader(cast, config_text, chain, upgrader, errors, notes):
    delay = int(cast.call(upgrader, "getMinDelay()(uint256)")[0].split()[0])
    wanted = int(read_table(config_text, f"upgrade.{chain}")["delay"].strip('"').replace("_", ""))
    if delay < wanted:
        errors.append(f"the new upgrader's delay is {delay} s, config.toml gives {wanted} s")
    if chain == MAINNET_CHAIN_ID and delay < MIN_MAINNET_UPGRADE_DELAY:
        errors.append(f"the new upgrader's delay is {delay} s, under the {MIN_MAINNET_UPGRADE_DELAY} s mainnet minimum")
    notes.append(f"this upgrade moves the upgrader to {upgrader}: it runs only if the core's logic leaves the "
                 "Core__UpgraderChanged compare out. Check the new admin, proposers, executors, cancellers and queued "
                 "operations by hand")


def check_open(cast, proxy, errors):
    if cast.call(proxy, "upgradesLocked()(bool)")[0] == "true":
        errors.append("upgrades are locked: the proxy refuses every new logic contract")


def check_live_roles(cast, root, proxy, errors):
    check_role_table(cast, root, read_address(cast, proxy, "governance"), {"bindMetaVifi": proxy}, errors)


def check_new_logic(root, chain, cast, proxy, logic, libraries, upgrader=None, config_path="config.toml", notes=None):
    """Returns the errors. `upgrader` names the new upgrader when the upgrade is meant to move it."""
    root = Path(root)
    errors = []
    notes = [] if notes is None else notes
    if cast.chain_id() != chain:
        raise ValueError("RPC chain does not match CHAIN_ID")
    proxy, logic = address(proxy), address(logic)
    running = int(cast.storage(proxy, IMPLEMENTATION_SLOT), 16)
    if running == 0:
        raise ValueError(f"{proxy} has no implementation slot: pass the core proxy")
    if running == int(logic, 16):
        errors.append(f"the proxy already runs {logic}")
    current = read_address(cast, proxy, "upgrader")
    wanted = address(upgrader) if upgrader else current
    config_text = (root / config_path).read_text(encoding="utf-8")
    for name in LIBRARIES:
        section(errors, name, check_code, cast, root, name, libraries[name], libraries, errors, libraries[name])
    section(errors, "MetaVifi", check_code, cast, root, "MetaVifi", logic, libraries, errors)
    section(errors, "getters", check_getters, cast, proxy, logic, wanted, errors)
    section(errors, "immutables", check_immutables, cast, root, proxy, logic, wanted, errors)
    section(errors, "limits", check_core_limits, cast, root, config_text, logic, errors, notes)
    if wanted != current:
        section(errors, "upgrader", check_new_upgrader, cast, config_text, chain, wanted, errors, notes)
    section(errors, "lock", check_open, cast, proxy, errors)
    section(errors, "role table", check_live_roles, cast, root, proxy, errors)
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chain", type=int, required=True)
    parser.add_argument("--cast", default="cast")
    parser.add_argument("--rpc", action="append", required=True, help="repeat to cross-check a second provider")
    parser.add_argument("--core", required=True, help="the core proxy")
    parser.add_argument("--logic", required=True, help="the new logic contract")
    parser.add_argument("--library", action="append", default=[], help="Name=0xaddress, once for each of the eight")
    parser.add_argument("--upgrader", default="", help="the new upgrader, only when the upgrade is meant to move it")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    try:
        cast = chain_reader(args.chain, args.cast, args.rpc, LOG_QUERY_SIZE)
        notes = []
        errors = check_new_logic(root, args.chain, cast, args.core, args.logic, library_addresses(args.library),
                                 args.upgrader or None, notes=notes)
    except (ValueError, KeyError, TypeError, OSError) as error:
        parser.exit(1, f"error: {error}\n")
    for note in notes:
        print(f"note: {note}")
    for error in errors:
        print(f"error: {error}", file=sys.stderr)
    if errors:
        return 1
    print(f"the logic contract {args.logic} matches this checkout, the proxy {args.core} and config.toml")
    return 0


if __name__ == "__main__":
    sys.exit(main())
