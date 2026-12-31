"""Check a deployment against its record: the code on-chain, the wiring, the pinned addresses and the roles.

The trust anchor is this checkout. The tagged source builds the artifacts in out/, and the genesis record
names what was deployed. An address is accepted only when it is in that record and its code is what the
artifact says it should be. A look-alike contract at another address fails both tests. The third-party
addresses the contracts were built over (USDC, the PoolManager, Permit2, the Reclaim verifier) must also equal
the constants this checkout pins in script/helpers/Addresses.sol, so a genesis over look-alikes cannot agree
with its own record and pass.
"""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

from check_event_surface import strip_comments

ADDRESS = re.compile(r"0x[0-9a-fA-F]{40}\Z")
GENESIS = "DeployVifi.s.sol"
# VifiGovernance.sol compiles the role table of the core, the keeper and the vault: the binder, and the recorded name
# of the target it maps.
GOVERNANCE_SOURCE = "src/VifiGovernance.sol"
BINDERS = {"bindMetaVifi": "MetaVifi", "bindKeeper": "VifiKeeper", "bindVault": "VifiUSDC"}
# The gate doors genesis maps to the Curator, and the one it maps to the Guardian. The names mirror
# Deploy.bindOracleGate; the selectors come from the build, so the policy does not depend on what the record says.
CURATED_GATE_DOORS = ("registerCurrency", "bindProofRequest", "setGuard", "setBandBps", "setMoveBudgetBps",
                      "setTauO", "setTauM", "setTauStale", "resetAnchor")
GUARDIAN_GATE_DOORS = ("approveAnchorReset",)
LIBRARIES = (
    "AycLib", "AirlockLib", "WaterfallLib", "TerminationLib", "OtcLib", "GuarantorLib", "VARQLib", "MintLib"
)
# The two builds an AYC venue adapter may be: the ERC-4626 adapter and the sUSDS adapter.
ADAPTER_BUILDS = ("ERC4626Adapter", "SusdsAdapter")
# Where the pinned third-party addresses live, and the adapter getters that must answer with them. The
# sUSDS adapter holds its PSM3 and sUSDS as immutables, which the code comparison masks, so each is read back.
ADDRESSES_SOURCE = "script/helpers/Addresses.sol"
ADAPTER_PINS = {"SusdsAdapter": (("psm", "PSM3"), ("susds", "SUSDS"))}
# The Addresses.sol constant each rented dependency must equal, per chain. This mirrors Deploy.networkConfig
# (USDC, PoolManager), Deploy.keeper (Permit2) and Addresses.reclaimVerifier; a unit test parses those and fails
# when the two disagree. None is a dependency the chain does not pin: Base Sepolia runs over a mock USDC by design,
# so only the record vouches for it there. A chain with no row has no pins at all.
PINNED_DEPENDENCIES = {
    8453: {"usdc": "USDC", "pool_manager": "POOL_MANAGER", "permit2": "PERMIT2",
           "reclaim_verifier": "RECLAIM_VERIFIER"},
    84532: {"usdc": None, "pool_manager": "POOL_MANAGER_BASE_SEPOLIA", "permit2": "PERMIT2",
            "reclaim_verifier": "RECLAIM_VERIFIER_BASE_SEPOLIA"},
}
CONTRACTS = ("VifiGovernance", "MetaVifi", "TimelockController", "vpAMMHook", "ViFiFactory", "VifiKeeper", "VifiUSDC",
             "OracleGate", "OracleZk")
# The contracts behind an ERC-1967 proxy. Past deployed(), such a name means the address callers use, which is the
# proxy's. The record calls the logic contract by the name, so that address is kept under its own name.
PROXIED = ("MetaVifi", "OracleGate", "OracleZk", "VifiUSDC")
# A proxy that the construction of another proxy creates, and that other one. The record gives it no arguments.
CREATED_BY = {"OracleZk": "OracleGate"}
IMPLEMENTATION = "MetaVifiImplementation"
# The address that holds each build, where it is not the address of the same name.
CODE_AT = {name: f"{name}Implementation" for name in PROXIED}
# The ERC-1967 implementation slot of a proxy.
IMPLEMENTATION_SLOT = "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc"
# The ERC-1967 beacon slot of a hook proxy.
BEACON_SLOT = "0xa3f0ad74e5423aebfd80d3ef4346578335a9a72aeaee59ff6cb3582b35133d50"
# OpenZeppelin Initializable's namespaced slot: the low 8 bytes are the version initialize ran.
INITIALIZABLE_SLOT = "0xf0c57e16840df040f15088dc2f81fe391c3923bec73e23a9662efc9c229c6a00"
# The venue cap ramp: the fifth member of the registry at slot 21, one word per bound.
RAMP_SLOT = 25
RAMP_KEYS = ("initial_bps", "step_bps", "ceiling_bps", "window")
# Core immutable -> (table, key) of config.toml, for every number the core's constructor takes. The code comparison
# masks immutables and the core has no getter for these, so they are read out of the deployed logic code.
CORE_LIMITS = {
    "i_rrMax": ("core", "rr_max"),
    "i_pauseMax": ("governance.windows", "pause_max"),
    "i_defendWindow": ("governance.windows", "defend_window"),
    "i_defendCapBps": ("governance.caps", "defend_cap_bps"),
    "i_thetaMinFloor": ("termination", "theta_min_floor"),
    "i_thetaMinCeiling": ("termination", "theta_min_ceiling"),
    "i_graceWindow": ("termination", "grace_window"),
    "i_graceWindowFloor": ("termination", "grace_window_floor"),
    "i_graceWindowCeiling": ("termination", "grace_window_ceiling"),
    "i_pendingLossWindow": ("governance.windows", "pending_loss_window"),
}
# The shortest upgrade delay the deploy accepts on Base mainnet, as in script/helpers/Deploy.sol.
MIN_MAINNET_UPGRADE_DELAY = 7 * 24 * 3600
# RoleGranted(bytes32,address,address) and RoleRevoked(bytes32,address,address), which the timelock emits.
TIMELOCK_ROLE_GRANTED = "0x2f8788117e7eff1d82e926ec794901d17c78024a50270940304540a733656f0d"
TIMELOCK_ROLE_REVOKED = "0xf6391f5c32d9c69d2a47ea670b442974b53935d1edc7fd64eb21e047a839171b"
# Timelock role -> the config.toml governance keys that hold it. The timelock is its own admin.
TIMELOCK_ROLES = {
    "PROPOSER_ROLE": ("owner",),
    "EXECUTOR_ROLE": ("guardian",),
    "CANCELLER_ROLE": ("owner", "guardian"),
}
DEFAULT_ADMIN_ROLE = "0x" + "0" * 64
# Role name on VifiGovernance -> key in [governance.<chainId>].
ROLES = {
    "ADMIN_ROLE": "admin",
    "OWNER_ROLE": "owner",
    "CURATOR_ROLE": "curator",
    "ALLOCATOR_ROLE": "allocator",
    "GUARDIAN_ROLE": "guardian",
}
MAINNET_CHAIN_ID = 8453
ROLE_GRANTED = "0xf98448b987f1428e0e230e1f3c6e2ce15b5693eaf31827fbd0b1ec4b424ae7cf"
ROLE_REVOKED = "0xf229baa593af28c41b1d16b748cd7688f0c83aaf92d4be41c44005defe84c166"
# ExecutionSuccess(bytes32,uint256), which a Safe emits for each transaction its signers executed.
EXECUTION_SUCCESS = "0x442e715f626346e8c54381002da614f62bee8d27386535b2521ec8540898556e"
# ProofRequestBound(bytes32,address,string,bytes32,uint8,uint64), which OracleZk emits when the Curator binds a
# currency's proof request.
PROOF_REQUEST_BOUND = "0x1cf2ebf3393ae3835412df8ac42cfcff354e5cb7fde36794f08cf29559e08c5a"
# An immutable word below this is a number (a decimals count, a chain id) and a word at or above 2**160 is a hash or a
# short string. Only a word between the two can be an address.
ADDRESS_FLOOR = 2 ** 64
ADDRESS_CEILING = 2 ** 160
# The IPFS hash in solc's CBOR metadata ("ipfs", 34 bytes, then "solc"). It covers the compiler settings, and
# forge puts the checkout's absolute path into the remappings of nested libraries, so the hash differs between
# two checkouts that compile the same opcodes. It is masked, also inside embedded creation code.
METADATA_HASH = re.compile(r"(a264697066735822)[0-9a-f]{68}(64736f6c6343)")
# Blocks per eth_getLogs request. A paid provider takes this; the public Base endpoints take 200 at most.
LOG_QUERY_SIZE = 10_000


def address(value):
    if not isinstance(value, str) or not ADDRESS.fullmatch(value) or int(value, 16) == 0:
        raise ValueError("invalid or zero deployment address")
    return value.lower()


def load_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def masked(code):
    def mask(match):
        return match.group(1) + "0" * 68 + match.group(2) if match.start() % 2 == 0 else match.group(0)
    return METADATA_HASH.sub(mask, code.lower())


class Cast:
    """Reads from the chain through cast. Errors never carry the RPC URL, which can hold a key."""

    def __init__(self, cast, rpc, log_query_size=LOG_QUERY_SIZE):
        self._cast, self._rpc, self._log_query_size = cast, rpc, log_query_size
        # When set, every state read and the log range stop at this block.
        self.block = None

    def _run(self, *parts):
        try:
            return subprocess.run([self._cast, *parts, "--rpc-url", self._rpc], check=True,
                                  capture_output=True, text=True).stdout.strip()
        except (subprocess.CalledProcessError, OSError):
            raise ValueError(f"chain read failed: cast {parts[0]} {' '.join(parts[1:3])}") from None

    def _at(self):
        return ("--block", str(self.block)) if self.block is not None else ()

    def chain_id(self):
        return int(self._run("chain-id"))

    def block_number(self):
        return int(self._run("block-number"))

    def block_time(self):
        return int(self._run("block", "latest" if self.block is None else str(self.block), "--field", "timestamp"))

    def call(self, to, signature, *args):
        return self._run("call", to, signature, *args, *self._at()).splitlines()

    def code(self, to):
        return self._run("code", to, *self._at())

    def storage(self, to, slot):
        return self._run("storage", to, str(slot), *self._at())

    def receipt(self, tx_hash, field):
        # --async: without it cast waits for a transaction the chain has never seen.
        return self._run("receipt", tx_hash, field, "--async")

    def receipt_logs(self, tx_hash):
        return [_log(entry) for entry in json.loads(self._run("receipt", tx_hash, "--json", "--async"))["logs"]]

    def logs(self, where, from_block):
        to_block = "latest" if self.block is None else str(self.block)
        found = self._run("logs", "--address", where, "--from-block", str(from_block), "--to-block", to_block,
                          "--query-size", str(self._log_query_size), "--json")
        return [_log(entry) for entry in json.loads(found or "[]")]


def _log(entry):
    """The fields this tool reads. Providers add others, which must not make two RPCs disagree."""
    return {"address": entry["address"].lower(), "topics": [topic.lower() for topic in entry["topics"]],
            "data": entry["data"].lower(), "transactionHash": entry["transactionHash"].lower()}


class CrossCheckedCast:
    """Reads each value through every RPC at one block, and refuses a value they do not all give.

    One RPC can answer with the code and roles the record expects. Two independent providers must then both lie.
    """

    def __init__(self, casts):
        self._casts = casts
        block = min(cast.block_number() for cast in casts)
        for cast in casts:
            cast.block = block

    def __getattr__(self, name):
        def read(*args):
            answers = [getattr(cast, name)(*args) for cast in self._casts]
            if any(answer != answers[0] for answer in answers[1:]):
                raise ValueError(f"the RPCs disagree on {name} {' '.join(str(arg) for arg in args[:2])}")
            return answers[0]
        return read


def chain_reader(chain, cast, rpcs, log_query_size=LOG_QUERY_SIZE):
    """One RPC, or a cross-checked set. Base mainnet needs two different ones."""
    rpcs = list(dict.fromkeys(rpc for rpc in rpcs if rpc))
    if chain == MAINNET_CHAIN_ID and len(rpcs) < 2:
        raise ValueError("Base mainnet needs two different RPCs: pass --rpc twice (CHECK_RPC_URL_8453 in make)")
    if not rpcs:
        raise ValueError("no RPC")
    casts = [Cast(cast, rpc, log_query_size) for rpc in rpcs]
    return casts[0] if len(casts) == 1 else CrossCheckedCast(casts)


# Record -------------------------------------------------------------------------------------------------

def read_record(broadcast, chain, script=GENESIS):
    path = Path(broadcast) / script / str(chain) / "run-latest.json"
    if not path.exists():
        raise ValueError(f"no record at broadcast/{script}/{chain}/run-latest.json")
    return load_json(path)


def git(root, *args):
    result = subprocess.run(["git", *args], cwd=root, capture_output=True, text=True, encoding="utf-8")
    return result.returncode, result.stdout.strip()


def check_record_source(root, record):
    """The record's commit must be an ancestor of HEAD.

    Source may have moved since: a later release adds a currency or a venue against the live genesis. Whether
    the deployed code still equals the current build is the code comparison's question, and it fails loudly if not.
    """
    commit = record.get("commit")
    code, full = git(root, "rev-parse", "--verify", "--quiet", f"{commit}^{{commit}}") if commit else (1, "")
    if code != 0:
        raise ValueError("record names no commit that this checkout has")
    if git(root, "merge-base", "--is-ancestor", full, "HEAD")[0] != 0:
        raise ValueError("record was not built from an ancestor of HEAD")


def check_complete(record, chain):
    if record.get("pending"):
        raise ValueError("record has pending transactions: the broadcast did not finish")
    if len(record.get("receipts", [])) != len(record["transactions"]):
        raise ValueError("record has transactions without receipts: the broadcast did not finish")
    if any(receipt.get("status") != "0x1" for receipt in record["receipts"]):
        raise ValueError("record has a failed transaction")
    for tx in record["transactions"]:
        value = tx["transaction"]["chainId"]
        if (int(value, 0) if isinstance(value, str) else int(value)) != chain:
            raise ValueError("record belongs to another chain")


def check_receipts(cast, record, errors):
    """The record is a file; the chain is the authority. Each CREATE must be a mined, successful transaction
    that created the address the record names. (A CREATE2 through the proxy has no contract address in its receipt.)"""
    for tx in record["transactions"]:
        if tx.get("transactionType") != "CREATE":
            continue
        name = tx.get("contractName")
        created = cast.receipt(tx["hash"], "contractAddress")
        if address(created) != address(tx["contractAddress"]):
            errors.append(f"{name}: the receipt of {tx['hash']} created {created}, the record says {tx['contractAddress']}")
        if cast.receipt(tx["hash"], "status").split()[0].lower() not in ("true", "1", "0x1"):
            errors.append(f"{name}: the transaction {tx['hash']} did not succeed")


def deployed(record):
    """Name to address for every contract the record created, libraries included."""
    found = {}

    def add(name, where):
        where = address(where)
        # One address for each name the checks look up. Genesis creates a HookBeacon per hook kind.
        if found.setdefault(name, where) != where and name in LIBRARIES + CONTRACTS:
            raise ValueError(f"record deploys {name} more than once")

    for tx in record["transactions"]:
        if tx.get("transactionType") in ("CREATE", "CREATE2") and tx.get("contractName"):
            add(tx["contractName"], tx["contractAddress"])
        for extra in tx.get("additionalContracts") or []:
            if extra.get("contractName"):
                add(extra["contractName"], extra["address"])
    for entry in record.get("libraries", []):
        _, name, where = entry.rsplit(":", 2)
        add(name, where)
    missing = [name for name in LIBRARIES + CONTRACTS if name not in found]
    if missing:
        raise ValueError(f"record lacks {', '.join(missing)}: deploy the current genesis first")
    add_proxies(record, found)
    return found


def add_proxies(record, found):
    """Moves each PROXIED name from its logic contract to its proxy. A proxy that the record creates by itself is
    the one whose first constructor argument is the logic contract's address."""
    proxies = {}
    for tx in record["transactions"]:
        if tx.get("contractName") == "ERC1967Proxy" and tx.get("transactionType") in ("CREATE", "CREATE2"):
            logic = address((tx.get("arguments") or [None])[0])
            if proxies.setdefault(logic, tx) is not tx:
                raise ValueError(f"record deploys two proxies over the logic at {logic}")
    # A second proxy adds no entry of its own under this name.
    found.pop("ERC1967Proxy", None)
    for name in PROXIED:
        found[CODE_AT[name]] = found[name]
    for name in PROXIED:
        creator = CREATED_BY.get(name)
        tx = proxies.get(found[CODE_AT[creator or name]])
        if tx is None:
            raise ValueError(f"record has no proxy over {creator or name}: deploy the current genesis first")
        if creator is None:
            found[name] = address(tx["contractAddress"])
            continue
        inside = tx.get("additionalContracts") or []
        if len(inside) != 1:
            raise ValueError(f"the {creator} proxy's construction must create one contract, the {name} proxy")
        found[name] = address(inside[0]["address"])


def constructor_arguments(record, name):
    hits = [tx["arguments"] for tx in record["transactions"]
            if tx.get("contractName") == name and tx.get("transactionType") in ("CREATE", "CREATE2")]
    if len(hits) != 1 or not hits[0]:
        raise ValueError(f"record must hold exactly one {name} deployment with arguments")
    return hits[0]


# Code identity --------------------------------------------------------------------------------------------

def find_artifact(root, name):
    hits = sorted((Path(root) / "out").glob(f"*/{name}.json"))
    if len(hits) != 1:
        raise ValueError(f"expected one build artifact for {name} in out/, found {len(hits)}: run make compile")
    return load_json(hits[0])


def immutable_spans(artifact):
    refs = artifact["deployedBytecode"].get("immutableReferences", {})
    return [(span["start"], span["length"]) for spans in refs.values() for span in spans]


def expected_code(artifact, libraries):
    """The artifact's runtime code with library slots linked, and immutable slots and the metadata hash zeroed."""
    deployed_code = artifact["deployedBytecode"]
    text = masked(deployed_code["object"])[2:]
    for names in deployed_code.get("linkReferences", {}).values():
        for name, spans in names.items():
            if name not in libraries:
                raise ValueError(f"no recorded address for library {name}")
            for span in spans:
                start = span["start"] * 2
                text = text[:start] + libraries[name][2:] + text[start + span["length"] * 2:]
    code = bytearray.fromhex(text)
    for start, length in immutable_spans(artifact):
        code[start:start + length] = bytes(length)
    return bytes(code)


def code_difference(onchain_hex, artifact, libraries, self_address=None):
    """None when the on-chain code is the artifact's, else a short reason. Only immutables and the metadata hash
    may differ."""
    actual = bytearray.fromhex(masked(onchain_hex)[2:])
    expected = expected_code(artifact, libraries)
    spans = immutable_spans(artifact)
    if len(actual) != len(expected):
        return f"code is {len(actual)} bytes, the build is {len(expected)}"
    if self_address is not None:
        # A library stores its own address as its one immutable.
        for start, length in spans:
            if bytes(actual[start:start + length]) != bytes(length - 20) + bytes.fromhex(self_address[2:]):
                return "library does not hold its own address"
    for start, length in spans:
        actual[start:start + length] = bytes(length)
    if bytes(actual) != expected:
        offset = next(i for i, (a, b) in enumerate(zip(actual, expected)) if a != b)
        return f"code differs from the build at byte {offset}"
    return None


def check_code(cast, root, name, where, libraries, errors, self_address=None):
    onchain = cast.code(where)
    if onchain in ("", "0x", "0x0"):
        errors.append(f"{name} {where} has no code")
        return
    reason = code_difference(onchain, find_artifact(root, name), libraries, self_address)
    if reason:
        errors.append(f"{name} {where}: {reason}")


# Wiring and roles -----------------------------------------------------------------------------------------

def read_table(text, header):
    values, active = {}, False
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip()
        if line.startswith("["):
            active = line == f"[{header}]"
        elif active and "=" in line:
            key, value = line.split("=", 1)
            value = value.strip()
            if value.startswith("[") and not value.endswith("]"):
                raise ValueError("multi-line arrays are not supported in config.toml tables read by this tool")
            values[key.strip()] = value
    return values


def check_pointer(errors, label, actual, expected, source="the record says"):
    if address(actual) != address(expected):
        errors.append(f"{label} is {actual}, {source} {expected}")


def pinned_address(root, name):
    """The address constant `name` in this checkout's script/helpers/Addresses.sol."""
    text = (Path(root) / ADDRESSES_SOURCE).read_text(encoding="utf-8")
    # A commented-out constant is not a pin.
    text = re.sub(r"/\*.*?\*/|//[^\n]*", "", text, flags=re.S)
    hits = re.findall(rf"address\s+internal\s+constant\s+{name}\s*=\s*(0x[0-9a-fA-F]{{40}})\s*;", text)
    if len(hits) != 1:
        raise ValueError(f"{ADDRESSES_SOURCE} must pin exactly one address constant {name}")
    return hits[0]


def storage_address(cast, root, core, label):
    layout = find_artifact(root, "MetaVifi").get("storageLayout", {}).get("storage", [])
    entry = next((item for item in layout if item["label"] == label), None)
    if entry is None:
        raise ValueError(f"MetaVifi artifact has no storage entry {label}: build with storageLayout")
    word = int(cast.storage(core, entry["slot"]), 16)
    return "0x" + format((word >> (8 * int(entry["offset"]))) & (2 ** 160 - 1), "040x")


def check_door(cast, root, factory, names, errors):
    """The factory's vpAMM hook is a proxy that a HookBeacon of this build lists. That beacon obeys the core,
    holds its PoolManager and runs the recorded logic."""
    door = address(cast.call(factory, "vpammHook()(address)")[0])
    beacon = "0x" + format(int(cast.storage(door, BEACON_SLOT), 16) % 2**160, "040x")
    reasons = []
    check_code(cast, root, "HookBeacon", beacon, {}, reasons)
    if reasons:
        errors.extend(reasons)
        return
    # The code comparison masks the immutables, and the core is who may upgrade the hook.
    core = names["MetaVifi"]
    held = {core, cast.call(core, "poolManager()(address)")[0]}
    check_immutable_addresses(cast, root, "HookBeacon", beacon, held, errors)
    check_pointer(errors, "the vpAMM beacon's logic", cast.call(beacon, "implementation()(address)")[0],
                  names["vpAMMHook"])
    if cast.call(beacon, "isProxy(address)(bool)", door)[0] != "true":
        errors.append(f"factory.vpammHook() is {door}, which the beacon {beacon} does not list")


def check_wiring(cast, root, record, names, errors):
    core, factory, keeper = names["MetaVifi"], names["ViFiFactory"], names["VifiKeeper"]
    check_pointer(errors, "core.factory()", cast.call(core, "factory()(address)")[0], factory)
    check_pointer(errors, "core.keeper()", cast.call(core, "keeper()(address)")[0], keeper)
    check_pointer(errors, "core.governance()", cast.call(core, "governance()(address)")[0], names["VifiGovernance"])
    check_pointer(errors, "core vault slot", storage_address(cast, root, core, "vault"), names["VifiUSDC"])
    check_pointer(errors, "keeper.metaVifi()", cast.call(keeper, "metaVifi()(address)")[0], core)
    check_pointer(errors, "keeper.factory()", cast.call(keeper, "factory()(address)")[0], factory)
    check_door(cast, root, factory, names, errors)
    check_pointer(errors, "gate.zk()", cast.call(names["OracleGate"], "zk()(address)")[0], names["OracleZk"])
    check_pointer(errors, "zk.gate()", cast.call(names["OracleZk"], "gate()(address)")[0], names["OracleGate"])
    check_pointer(errors, "factory.meta()", cast.call(factory, "meta()(address)")[0], core)
    check_pointer(errors, "factory.oracleGate()", cast.call(factory, "oracleGate()(address)")[0], names["OracleGate"])
    check_pointer(errors, "vpAMMHook.metaVifi()", cast.call(names["vpAMMHook"], "metaVifi()(address)")[0], core)
    pool_manager = cast.call(core, "poolManager()(address)")[0]
    check_pointer(errors, "keeper.poolManager()", cast.call(keeper, "poolManager()(address)")[0], pool_manager,
                  "the core's is")
    check_pointer(errors, "vpAMMHook.poolManager()", cast.call(names["vpAMMHook"], "poolManager()(address)")[0],
                  pool_manager, "the core's is")
    usdc = constructor_arguments(record, "VifiUSDC")[1]
    check_pointer(errors, "core.usdc()", cast.call(core, "usdc()(address)")[0], usdc)
    check_pointer(errors, "keeper.usdc()", cast.call(keeper, "usdc()(address)")[0], usdc)
    check_pointer(errors, "vault.asset()", cast.call(names["VifiUSDC"], "asset()(address)")[0], usdc)
    check_gate_doors(cast, root, names, errors)


def pinned_dependencies(root, chain):
    """Key to (constant name, pinned address) for this chain, or None when the chain has no row. A dependency the
    chain does not pin maps to (None, None)."""
    table = PINNED_DEPENDENCIES.get(chain)
    if table is None:
        return None
    return {key: (constant, pinned_address(root, constant) if constant else None) for key, constant in table.items()}


def check_pins(cast, root, chain, names, errors, notes):
    """The rented dependencies are the chain's canonical ones, not the record's word for them.

    The record names what the deploy passed to each constructor, so a genesis over a look-alike USDC or PoolManager
    still agrees with itself. The anchor is Addresses.sol in this checkout, the file the deploy helper takes its
    addresses from.
    """
    pins = pinned_dependencies(root, chain)
    if pins is None:
        notes.append(f"chain {chain} has no pinned third-party addresses: USDC, PoolManager, Permit2 and the Reclaim "
                     "verifier are compared with the record only")
        return
    core, keeper = names["MetaVifi"], names["VifiKeeper"]
    reads = (("usdc", "core.usdc()", core, "usdc()(address)"),
             ("pool_manager", "core.poolManager()", core, "poolManager()(address)"),
             ("permit2", "keeper.permit2()", keeper, "permit2()(address)"))
    for key, label, where, signature in reads:
        actual = cast.call(where, signature)[0]
        constant, pinned = pins[key]
        if pinned is None:
            notes.append(f"{label} is {actual}: chain {chain} pins no {key}, so only the record vouches for it")
        else:
            check_pointer(errors, label, actual, pinned, f"the pinned {constant} in {ADDRESSES_SOURCE} is")


def immutable_addresses(onchain_hex, artifact, where):
    """The address-shaped words in the immutable slots of the code at `where`.

    A slot holds a 32-byte word. A word below 2**64 is a number, one at or above 2**160 is a hash or a short string,
    and neither can be an address, so a contract that also keeps those still reads cleanly.
    """
    code = bytes.fromhex(onchain_hex[2:])
    found = set()
    for start, length in immutable_spans(artifact):
        if start + length > len(code):
            raise ValueError(f"{where} is shorter than its immutable slots")
        word = int.from_bytes(code[start:start + length], "big")
        if ADDRESS_FLOOR <= word < ADDRESS_CEILING:
            found.add("0x" + format(word, "040x"))
    return found


def check_immutable_addresses(cast, root, name, where, expected, errors):
    """The addresses a contract holds as immutables are exactly `expected`.

    The code comparison masks immutables and some have no getter (the authority of the gate, the keeper and the
    vault), so the values are read out of the deployed code. `expected` is built from what the other getters
    report. All but one immutable of each contract is then pinned by a getter, so the set can only match when the
    one without a getter holds the address it should.
    """
    found = immutable_addresses(cast.code(where), find_artifact(root, name), where)
    expected = {address(value) for value in expected}
    for stray in sorted(found - expected):
        errors.append(f"{name} {where} holds {stray} as an immutable, which the wiring does not give it")
    for missing in sorted(expected - found):
        errors.append(f"{name} {where} does not hold {missing} as an immutable")


def check_immutables(cast, root, names, errors):
    """The authority and every other address immutable of the gate, the oracle, the keeper and the vault."""
    core, governance = names["MetaVifi"], names["VifiGovernance"]
    usdc = cast.call(core, "usdc()(address)")[0]
    pool_manager = cast.call(core, "poolManager()(address)")[0]
    permit2 = cast.call(names["VifiKeeper"], "permit2()(address)")[0]
    keeper = {pool_manager, core, names["ViFiFactory"], permit2, usdc, governance}
    section(errors, "VifiKeeper", check_immutable_addresses, cast, root, "VifiKeeper", names["VifiKeeper"], keeper,
            errors)
    # Each logic contract also holds its own address, which the upgrade guard compares against.
    for name, values in (("MetaVifi", {governance, usdc, pool_manager, names["TimelockController"]}),
                         ("OracleGate", {governance, core, pool_manager}), ("OracleZk", {core, pool_manager}),
                         ("VifiUSDC", {usdc, core, governance, pool_manager})):
        logic = names[CODE_AT[name]]
        section(errors, name, check_immutable_addresses, cast, root, name, logic, values | {logic}, errors)


def immutable_declarations(artifact):
    """AST id to (name, type) for each immutable the artifact's own source file declares. solc keys
    immutableReferences by that id."""
    tree = artifact.get("ast")
    if not tree:
        raise ValueError("the build artifact has no AST: build with ast = true in foundry.toml (make compile)")
    found, pending = {}, [tree]
    while pending:
        node = pending.pop()
        if isinstance(node, list):
            pending.extend(node)
        elif isinstance(node, dict):
            if node.get("nodeType") == "VariableDeclaration" and node.get("mutability") == "immutable":
                found[str(node["id"])] = (node["name"], node["typeDescriptions"]["typeString"])
            pending.extend(node.values())
    return found


def config_number(config_text, table, key):
    value = read_table(config_text, table).get(key)
    if value is None:
        raise ValueError(f"config.toml has no [{table}] {key}")
    return int(value.strip('"').replace("_", ""))


def check_core_limits(cast, root, config_text, where, errors, notes):
    """Every number built into the logic contract at `where` is the one config.toml gives."""
    artifact = find_artifact(root, "MetaVifi")
    declared = immutable_declarations(artifact)
    references = artifact["deployedBytecode"].get("immutableReferences", {})
    code = bytes.fromhex(cast.code(where)[2:])

    def words(identifier):
        found = set()
        for span in references[identifier]:
            end = span["start"] + span["length"]
            if end > len(code):
                raise ValueError(f"{where} is shorter than its immutable slots")
            found.add(int.from_bytes(code[span["start"]:end], "big"))
        return found

    numbers = {name: identifier for identifier, (name, kind) in declared.items()
               if kind != "address" and not kind.startswith("contract ")}
    for name in sorted(set(numbers) - set(CORE_LIMITS)):
        errors.append(f"the core's {name} has no config.toml key in CORE_LIMITS, so nothing checks it")
    for name, (table, key) in CORE_LIMITS.items():
        if name not in numbers:
            errors.append(f"the build declares no {name}, so [{table}] {key} is not checked")
        elif numbers[name] not in references:
            notes.append(f"the core's code holds no copy of {name}: only the constructor reads it")
        else:
            wanted, actual = config_number(config_text, table, key), words(numbers[name])
            if actual != {wanted}:
                errors.append(f"the core's {name} is {', '.join(str(word) for word in sorted(actual))}, config.toml "
                              f"gives [{table}] {key} = {wanted}")
    # The one immutable declared outside MetaVifi.sol is the upgrade guard's copy of the logic contract's address.
    for identifier in references:
        if identifier not in declared and words(identifier) != {int(where, 16)}:
            errors.append(f"the core at {where} holds an immutable that MetaVifi.sol does not declare")


def check_initialized(cast, where, label, errors):
    """initialize ran once. A proxy built without it lets anyone call it."""
    version = int(cast.storage(where, INITIALIZABLE_SLOT), 16) % 2**64
    if version != 1:
        errors.append(f"{label}'s initialized version is {version}, expected 1")


def check_proxy(cast, names, name, label, errors):
    """The proxy runs the recorded logic contract and is initialized."""
    word = int(cast.storage(names[name], IMPLEMENTATION_SLOT), 16)
    check_pointer(errors, f"{label}'s implementation", "0x" + format(word, "040x"), names[CODE_AT[name]])
    check_initialized(cast, names[name], label, errors)


def check_ramp(cast, config_text, core, errors):
    """The ramp that initialize wrote is config.toml's."""
    ramp = read_table(config_text, "ayc.ramp")
    for offset, key in enumerate(RAMP_KEYS):
        actual = int(cast.storage(core, RAMP_SLOT + offset), 16)
        wanted = int(ramp[key])
        if actual != wanted:
            errors.append(f"the ramp's {key} is {actual}, config.toml gives {wanted}")


def check_vault(cast, config_text, vault, errors):
    """initialize wrote config.toml's epoch timing, and the proxy answers with a share name and symbol.

    The Curator can retune the timing afterwards, so only verify-genesis runs this.
    """
    timing = [int(line.split()[0]) for line in cast.call(vault, "epochTiming()(uint64,uint64)")]
    for actual, key in zip(timing, ("cooldown_seconds", "epoch_length_seconds"), strict=True):
        wanted = config_number(config_text, "vault_epochs", key)
        if actual != wanted:
            errors.append(f"the vault's {key} is {actual}, config.toml gives {wanted}")
    for function in ("name", "symbol"):
        if cast.call(vault, f"{function}()(string)")[0] in ("", '""'):
            errors.append(f"the vault's {function}() is empty")


def check_upgrade(cast, config_text, chain, names, errors, notes):
    """Each proxy runs the recorded logic contract, and only the timelock, the core's upgrader, can replace it.

    An upgraded proxy fails the first check until this tool reads the record of the upgrade.
    """
    core, timelock = names["MetaVifi"], names["TimelockController"]
    check_proxy(cast, names, "MetaVifi", "the proxy", errors)
    check_proxy(cast, names, "OracleGate", "the OracleGate proxy", errors)
    check_proxy(cast, names, "OracleZk", "the OracleZk proxy", errors)
    check_proxy(cast, names, "VifiUSDC", "the VifiUSDC proxy", errors)
    check_pointer(errors, "core.upgrader()", cast.call(core, "upgrader()(address)")[0], timelock)
    check_ramp(cast, config_text, core, errors)
    delay = int(cast.call(timelock, "getMinDelay()(uint256)")[0].split()[0])
    wanted = int(read_table(config_text, f"upgrade.{chain}")["delay"].strip('"').replace("_", ""))
    if delay != wanted:
        errors.append(f"the upgrade delay is {delay} s, config.toml gives {wanted} s")
    if chain == MAINNET_CHAIN_ID and delay < MIN_MAINNET_UPGRADE_DELAY:
        errors.append(f"the upgrade delay is {delay} s, under the {MIN_MAINNET_UPGRADE_DELAY} s mainnet minimum")
    notes.append(f"upgrades are open, through the timelock {timelock} after {delay} s")


def timelock_members(cast, config_text, chain, names):
    """Role id to the accounts that must hold it, and role id to its name."""
    holders = read_table(config_text, f"governance.{chain}")
    timelock = names["TimelockController"]
    expected = {DEFAULT_ADMIN_ROLE: {timelock}}
    labels = {DEFAULT_ADMIN_ROLE: "DEFAULT_ADMIN_ROLE"}
    for role_name, keys in TIMELOCK_ROLES.items():
        role = cast.call(timelock, f"{role_name}()(bytes32)")[0].strip().lower()
        expected[role] = {address(holders[key].strip('"')) for key in keys}
        labels[role] = role_name
    return expected, labels


def check_timelock_roles(cast, record, config_text, chain, names, errors):
    """The configured Safes hold their timelock roles, the deploy key holds none, and no role is open to all."""
    timelock = names["TimelockController"]
    expected, labels = timelock_members(cast, config_text, chain, names)
    deployer = address(record["transactions"][0]["transaction"]["from"])
    anyone = "0x" + "0" * 40
    for role, accounts in expected.items():
        for account in sorted(accounts):
            if cast.call(timelock, "hasRole(bytes32,address)(bool)", role, account)[0] != "true":
                errors.append(f"{account} does not hold the timelock's {labels[role]}")
        for outsider, label in ((deployer, "the deploy key"), (anyone, "any account (the zero address)")):
            if cast.call(timelock, "hasRole(bytes32,address)(bool)", role, outsider)[0] == "true":
                errors.append(f"{label} holds the timelock's {labels[role]}")


def check_timelock_events(cast, record, config_text, chain, names, errors):
    """Replay the timelock's events, because AccessControl cannot list role members.

    The deploy key is the timelock's admin for part of genesis. A key that leaks then could add a proposer or queue
    an upgrade. So each event must come from a genesis transaction or from one a configured Safe executed, and the
    members the role events leave must be the expected ones only.
    """
    holders = read_table(config_text, f"governance.{chain}")
    safes = {address(holders[key].strip('"')) for keys in TIMELOCK_ROLES.values() for key in keys}
    expected, labels = timelock_members(cast, config_text, chain, names)
    timelock = names["TimelockController"]
    genesis = {tx["hash"].lower() for tx in record["transactions"]}
    created = next(tx["hash"] for tx in record["transactions"]
                   if tx.get("contractName") == "TimelockController" and tx.get("transactionType") == "CREATE")
    members, outside = {}, set()
    for log in cast.logs(timelock, int(cast.receipt(created, "blockNumber").split()[0], 0)):
        tx = log["transactionHash"]
        if tx not in genesis and tx not in outside:
            outside.add(tx)
            if not any(entry["address"] in safes and entry["topics"][:1] == [EXECUTION_SUCCESS]
                       for entry in cast.receipt_logs(tx)):
                errors.append(f"the timelock changed in {tx}, which is not a genesis transaction or a Safe execution")
        if log["topics"][0] in (TIMELOCK_ROLE_GRANTED, TIMELOCK_ROLE_REVOKED):
            role, account = log["topics"][1], "0x" + log["topics"][2][-40:]
            if log["topics"][0] == TIMELOCK_ROLE_GRANTED:
                members.setdefault(role, set()).add(account)
            else:
                members.get(role, set()).discard(account)
    for role, accounts in sorted(members.items()):
        for account in sorted(accounts - expected.get(role, set())):
            errors.append(f"{account} holds the timelock's {labels.get(role, role)}, and nothing gives it that role")


def check_proof_requests(cast, root, record, chain, names, errors, notes):
    """Every bound proof request names the chain's official Reclaim verifier.

    Genesis binds none, so this reads the events the OracleZk has emitted since the gate was created and the
    live request of each currency they name. The Curator binds a request, and a verifier that is not Reclaim's
    would accept any rate it signs.
    """
    pins = pinned_dependencies(root, chain)
    if pins is None:
        return
    constant, pinned = pins["reclaim_verifier"]
    zk = names["OracleZk"]
    created = next(tx["hash"] for tx in record["transactions"]
                   if tx.get("contractName") == "OracleGate" and tx.get("transactionType") == "CREATE")
    logs = cast.logs(zk, int(cast.receipt(created, "blockNumber").split()[0], 0))
    currencies = list(dict.fromkeys(log["topics"][1] for log in logs
                                    if log["address"] == zk and log["topics"][0] == PROOF_REQUEST_BOUND))
    for currency in currencies:
        verifier = cast.call(zk, "proofRequests(bytes32)(address,string,bytes32)", currency)[0]
        check_pointer(errors, f"OracleZk proof request of {currency}", verifier, pinned,
                      f"the pinned {constant} in {ADDRESSES_SOURCE} is")
    notes.append(f"{len(currencies)} proof request(s) bound" + (f", each on the pinned {constant}" if currencies else ""))


def report_delays(cast, governance, config_text, chain, notes):
    """Print the Curator's execution delay and the role grant delay of each role as the governance reports them now.

    Nothing is compared: no delay lives in config. The operator reads these against the delay they meant to set.
    """
    holders = read_table(config_text, f"governance.{chain}")
    curator = int(cast.call(governance, "CURATOR_ROLE()(uint64)")[0].split()[0])
    _, current, pending, effect = (int(line.split()[0]) for line in
                                       cast.call(governance, "getAccess(uint64,address)(uint48,uint32,uint32,uint48)",
                                                 str(curator), address(holders["curator"].strip('"'))))
    line = f"Curator execution delay {current} s"
    if effect > cast.block_time():
        line += f", changing to {pending} s at unix time {effect}"
    grants = []
    for role_name, key in ROLES.items():
        role = int(cast.call(governance, f"{role_name}()(uint64)")[0].split()[0])
        grants.append(f"{key} {int(cast.call(governance, 'getRoleGrantDelay(uint64)(uint32)', str(role))[0].split()[0])} s")
    notes.append(f"{line}; role grant delay: {', '.join(grants)}")


def check_gate_doors(cast, root, names, errors):
    identifiers = find_artifact(root, "OracleGate").get("methodIdentifiers", {})
    governance, gate = names["VifiGovernance"], names["OracleGate"]
    curator = int(cast.call(governance, "CURATOR_ROLE()(uint64)")[0].split()[0])
    guardian = int(cast.call(governance, "GUARDIAN_ROLE()(uint64)")[0].split()[0])
    for doors, role, holder in ((CURATED_GATE_DOORS, curator, "Curator"), (GUARDIAN_GATE_DOORS, guardian, "Guardian")):
        for door in doors:
            selectors = [selector for signature, selector in identifiers.items() if signature.split("(")[0] == door]
            if len(selectors) != 1:
                raise ValueError(f"the OracleGate build has no single {door}")
            actual = cast.call(governance, "getTargetFunctionRole(address,bytes4)(uint64)", gate, "0x" + selectors[0])[0]
            if int(actual.split()[0]) != role:
                errors.append(f"OracleGate.{door} maps to role {actual}, not the {holder}'s {role}")


def role_table(root):
    """(binder, function name, role constant) for each selector that VifiGovernance.sol's binders map."""
    text = strip_comments((Path(root) / GOVERNANCE_SOURCE).read_text(encoding="utf-8"))
    rows, binds = [], 0
    for binder in BINDERS:
        body = re.search(rf"function\s+{binder}\s*\(.*?\n    \}}", text, re.S)
        if not body:
            raise ValueError(f"{GOVERNANCE_SOURCE} has no {binder}")
        body = body.group(0)
        sizes = dict(re.findall(r"(\w+)\s*=\s*new bytes4\[\]\((\d+)\)", body))
        bound = re.findall(r"\b_bind\(\s*\w+\s*,\s*(\w+)\s*,\s*(\w+)\s*\)", body)
        binds += len(bound)
        if sorted(sizes) != sorted(array for array, _ in bound):
            raise ValueError(f"{GOVERNANCE_SOURCE}: {binder} does not bind each selector array once")
        for array, role in bound:
            entries = re.findall(rf"\b{array}\[(\d+)\]\s*=\s*\w+\.(\w+)\.selector", body)
            if sorted(int(index) for index, _ in entries) != list(range(int(sizes[array]))):
                raise ValueError(f"{GOVERNANCE_SOURCE}: cannot read every entry of {array} in {binder}")
            rows += [(binder, function, role) for _, function in entries]
    if binds != len(re.findall(r"(?<!function )\b_bind\(", text)):
        raise ValueError(f"{GOVERNANCE_SOURCE} binds selectors outside {', '.join(BINDERS)}")
    return rows


def check_role_table(cast, root, governance, targets, errors):
    """The live role of each selector is the one VifiGovernance.sol of this checkout compiles.

    A binder writes the table once. A function that an upgrade adds, or whose arguments it changes, has a new selector
    with no row, and AccessManager gives such a selector to the Admin with no delay. `targets` maps a binder to the
    address it bound; a binder with no address is skipped.
    """
    identifiers, roles = {}, {}
    for binder, function, role in role_table(root):
        if binder not in targets:
            continue
        contract = BINDERS[binder]
        if contract not in identifiers:
            identifiers[contract] = find_artifact(root, contract).get("methodIdentifiers", {})
        selectors = [selector for signature, selector in identifiers[contract].items()
                     if signature.split("(")[0] == function]
        if len(selectors) != 1:
            raise ValueError(f"the {contract} build has no single {function}")
        if role not in roles:
            roles[role] = int(cast.call(governance, f"{role}()(uint64)")[0].split()[0])
        selector, target = "0x" + selectors[0], targets[binder]
        actual = int(cast.call(governance, "getTargetFunctionRole(address,bytes4)(uint64)", target, selector)[0].split()[0])
        if actual != roles[role]:
            errors.append(f"governance maps {contract}.{function} ({selector}) to role {actual}, not the {role} "
                          f"{roles[role]}: the Admin sends setTargetFunctionRole({target}, [{selector}], {roles[role]})")


def check_roles(cast, record, governance, config_text, chain, errors):
    """The configured holders hold their roles and the deploy key holds none.

    No delay is compared: the config holds none. Genesis grants every role at delay 0 and the Owner sets the
    Curator's delay on the role afterwards, so the live role is the only source of a delay.
    """
    holders = read_table(config_text, f"governance.{chain}")
    deployer = address(record["transactions"][0]["transaction"]["from"])
    for role_name, key in ROLES.items():
        role = int(cast.call(governance, f"{role_name}()(uint64)")[0].split()[0])
        holder = address(holders[key].strip('"'))
        member = cast.call(governance, "hasRole(uint64,address)(bool,uint32)", str(role), holder)
        if member[0] != "true":
            errors.append(f"{key} {holder} does not hold {role_name}")
        if cast.call(governance, "hasRole(uint64,address)(bool,uint32)", str(role), deployer)[0] == "true":
            errors.append(f"the deploy key {deployer} still holds {role_name}")


def check_governance_events(cast, record, governance, config_text, chain, errors):
    """Replay every event the governance has emitted, because AccessManager cannot list role members.

    The deploy key holds every role until the last genesis transaction. A key that leaks in that window can grant
    a role or remap a selector, and hasRole on the configured holders still passes. So each event must come from
    a genesis transaction or from one that a configured Safe executed, and the role members the events leave must
    be the configured holders only.
    """
    holders = read_table(config_text, f"governance.{chain}")
    safes = {address(holders[key].strip('"')) for key in ROLES.values()}
    expected = {int(cast.call(governance, f"{role_name}()(uint64)")[0].split()[0]): address(holders[key].strip('"'))
                for role_name, key in ROLES.items()}
    genesis = {tx["hash"].lower() for tx in record["transactions"]}
    created = next(tx["hash"] for tx in record["transactions"]
                   if tx.get("contractName") == "VifiGovernance" and tx.get("transactionType") == "CREATE")
    members, outside = {}, set()
    for log in cast.logs(governance, int(cast.receipt(created, "blockNumber").split()[0], 0)):
        tx = log["transactionHash"]
        if tx not in genesis and tx not in outside:
            outside.add(tx)
            if not any(entry["address"] in safes and entry["topics"][:1] == [EXECUTION_SUCCESS]
                       for entry in cast.receipt_logs(tx)):
                errors.append(f"governance changed in {tx}, which is not a genesis transaction or a Safe execution")
        if log["topics"][0] in (ROLE_GRANTED, ROLE_REVOKED):
            role, account = int(log["topics"][1], 16), "0x" + log["topics"][2][-40:]
            if log["topics"][0] == ROLE_GRANTED:
                members.setdefault(role, set()).add(account)
            else:
                members.get(role, set()).discard(account)
    for role, accounts in sorted(members.items()):
        for account in sorted(accounts - {expected.get(role)}):
            errors.append(f"{account} holds role {role}, and the config does not give it that role")


# Operator inputs ------------------------------------------------------------------------------------------

def check_inputs(names, supplied, errors):
    expected = {"core": "MetaVifi", "keeper": "VifiKeeper", "oracle_gate": "OracleGate",
                "lp_vault": "VifiUSDC", "governance": "VifiGovernance"}
    for key, name in expected.items():
        value = supplied.get(key)
        if value and address(value) != names[name]:
            errors.append(f"{key.upper()} {value} is not the {name} in the record ({names[name]})")


def check_adapter(cast, root, adapter, names, errors):
    """An adapter is deployed per venue and is not in the genesis record, so its code is the proof.

    The code is the build's, so the immutables it reports are honest. Whether its vault is approved is
    the propose script's check, which knows the chain's default vault. An adapter is one of the two venue
    builds: the ERC-4626 adapter or the sUSDS adapter. The sUSDS adapter's PSM3 and sUSDS are immutables, so they
    are read back and compared with the constants pinned in script/helpers/Addresses.sol.
    """
    where = address(adapter)
    reasons = []
    build = None
    for name in ADAPTER_BUILDS:
        attempt = []
        check_code(cast, root, name, where, {}, attempt)
        if not attempt:
            build = name
            break
        reasons += attempt
    else:
        errors.extend(reasons)
    check_pointer(errors, "adapter.metaVifi()", cast.call(where, "metaVifi()(address)")[0], names["MetaVifi"])
    # Immutables are masked in the code comparison, so each one is read back and compared here.
    check_pointer(errors, "adapter.usdc()", cast.call(where, "usdc()(address)")[0], cast.call(names["MetaVifi"], "usdc()(address)")[0])
    for getter, constant in ADAPTER_PINS.get(build, ()):
        check_pointer(errors, f"adapter.{getter}()", cast.call(where, f"{getter}()(address)")[0],
                      pinned_address(root, constant), f"the pinned {constant} in {ADDRESSES_SOURCE} is")


def section(errors, label, function, *args):
    """Run one group of checks. A failed chain read there is an error to report, not a reason to hide the rest."""
    try:
        return function(*args)
    except ValueError as error:
        errors.append(f"{label}: {error}")


def verify(root, chain, cast, supplied=None, adapter=None, broadcast=None, config_path="config.toml",
           replay_events=False, notes=None):
    """Returns the errors and the names of the recorded contracts. Facts the operator reads, such as the live
    delays, are appended to `notes` and are never errors."""
    root = Path(root)
    errors = []
    notes = [] if notes is None else notes
    record = read_record(broadcast or root / "broadcast", chain)
    check_record_source(root, record)
    check_complete(record, chain)
    names = deployed(record)
    if cast.chain_id() != chain:
        raise ValueError("RPC chain does not match CHAIN_ID")
    libraries = {name: names[name] for name in LIBRARIES}
    for name in LIBRARIES:
        section(errors, name, check_code, cast, root, name, names[name], libraries, errors, names[name])
    for name in CONTRACTS:
        section(errors, name, check_code, cast, root, name, names[CODE_AT.get(name, name)], libraries, errors)
    for name in PROXIED:
        section(errors, f"{name} proxy", check_code, cast, root, "ERC1967Proxy", names[name], libraries, errors)
    section(errors, "receipts", check_receipts, cast, record, errors)
    section(errors, "wiring", check_wiring, cast, root, record, names, errors)
    section(errors, "pinned addresses", check_pins, cast, root, chain, names, errors, notes)
    section(errors, "immutables", check_immutables, cast, root, names, errors)
    config_text = (root / config_path).read_text(encoding="utf-8")
    section(errors, "limits", check_core_limits, cast, root, config_text, names[IMPLEMENTATION], errors, notes)
    section(errors, "roles", check_roles, cast, record, names["VifiGovernance"], config_text, chain, errors)
    targets = {binder: names[name] for binder, name in BINDERS.items()}
    section(errors, "role table", check_role_table, cast, root, names["VifiGovernance"], targets, errors)
    section(errors, "upgrade", check_upgrade, cast, config_text, chain, names, errors, notes)
    section(errors, "timelock roles", check_timelock_roles, cast, record, config_text, chain, names, errors)
    # Reads every log since genesis, so only verify-genesis asks for it. After the role sweep only the Safes can
    # change governance, so the per-recipe input checks do not repeat it. The delays are printed there too, for the
    # operator who has just run genesis.
    if replay_events:
        section(errors, "delays", report_delays, cast, names["VifiGovernance"], config_text, chain, notes)
        section(errors, "vault", check_vault, cast, config_text, names["VifiUSDC"], errors)
        section(errors, "governance events", check_governance_events, cast, record, names["VifiGovernance"],
                config_text, chain, errors)
        section(errors, "proof requests", check_proof_requests, cast, root, record, chain, names, errors, notes)
        section(errors, "timelock events", check_timelock_events, cast, record, config_text, chain, names, errors)
    check_inputs(names, supplied or {}, errors)
    if adapter:
        section(errors, "adapter", check_adapter, cast, root, adapter, names, errors)
    return errors, names


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chain", type=int, required=True)
    parser.add_argument("--cast", default="cast")
    parser.add_argument("--rpc", action="append", required=True, help="repeat to cross-check a second provider")
    parser.add_argument("--log-query-size", type=int, default=LOG_QUERY_SIZE)
    parser.add_argument("--replay-events", action="store_true", help="also replay every governance and proof-request event, and print the live role delays")
    parser.add_argument("--broadcast-dir", default="")
    for flag in ("core", "keeper", "oracle-gate", "lp-vault", "governance", "adapter"):
        parser.add_argument(f"--{flag}", default="")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    supplied = {key: getattr(args, key) for key in ("core", "keeper", "oracle_gate", "lp_vault", "governance")}
    try:
        cast = chain_reader(args.chain, args.cast, args.rpc, args.log_query_size)
        notes = []
        errors, names = verify(root, args.chain, cast, supplied, args.adapter, args.broadcast_dir or None,
                               replay_events=args.replay_events, notes=notes)
    except (ValueError, KeyError, TypeError, OSError) as error:
        parser.exit(1, f"error: {error}\n")
    for note in notes:
        print(f"note: {note}")
    for error in errors:
        print(f"error: {error}", file=sys.stderr)
    if errors:
        return 1
    print(f"verified {len(names)} contracts, the wiring, the pinned addresses and the roles on chain {args.chain}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
