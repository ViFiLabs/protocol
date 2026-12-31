"""Check a deployment against its record: the code on-chain, the wiring, the pinned addresses and the roles.

The trust anchor is this checkout. The tagged source builds the artifacts in out/, and the genesis record
names what was deployed. An address is accepted only when it is in that record and its code is what the
artifact says it should be. A look-alike contract at another address fails both tests. The logic contract behind
a proxy or a hook beacon is the exception, because an upgrade replaces it: it is read from the proxy or the beacon,
and a note says when genesis did not create it. Its code, immutables included, must be what the build's constructor
returns there with the arguments of this deployment, so the RPC must take an eth_call with a state override. The third-party
addresses the contracts were built over (USDC, the PoolManager, Permit2, the Reclaim verifier) must also equal
the constants this checkout pins in script/helpers/Addresses.sol, so a genesis over look-alikes cannot agree
with its own record and pass.

With --upgrade, the planned logic contracts take the place of the live ones, so the whole check runs against them
before the upgrade is queued and before it runs. It then also reads the upgrade timelock for operations that wait
there, and compares the storage layout with the genesis release and each later one.
"""

import argparse
import itertools
import json
import re
import subprocess
import sys
from pathlib import Path

import check_storage_layout as layout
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
CONTRACTS = ("VifiGovernance", "MetaVifi", "TimelockController", "vpAMMHook", "ssAMMHook", "VARQHook", "ViFiFactory",
             "VifiKeeper", "VifiUSDC", "OracleGate", "OracleZk")
# The contracts behind an ERC-1967 proxy. Past deployed(), such a name means the address callers use, which is the
# proxy's. The record calls the logic contract by the name, so that address is kept under its own name.
PROXIED = ("MetaVifi", "OracleGate", "OracleZk", "VifiUSDC")
# The contracts an upgrade can replace, as UPGRADE names them.
UPGRADEABLE = ("MetaVifi", "ssAMMHook", "VARQHook", "vpAMMHook", "OracleGate", "OracleZk", "VifiUSDC")
# Each hook with the factory getter of its HookBeacon. The factory has none for the vpAMM beacon.
HOOKS = {"ssAMMHook": "ssammBeacon", "VARQHook": "varqBeacon", "vpAMMHook": None}
# upgradeToAndCall(address,bytes) and upgradeTo(address), which the data of an upgrade may not call.
UPGRADE_SELECTORS = ("0x4f1ef286", "0x3659cfe6")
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
# The config.toml (table, key) of each number MetaVifi's constructor takes after the governance, in its order.
CORE_ARGUMENTS = (
    ("governance.windows", "pause_max"),
    ("governance.windows", "defend_window"),
    ("governance.caps", "defend_cap_bps"),
    ("termination", "theta_min_floor"),
    ("termination", "theta_min_ceiling"),
    ("termination", "grace_window"),
    ("termination", "grace_window_floor"),
    ("termination", "grace_window_ceiling"),
    ("governance.windows", "pending_loss_window"),
)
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
# CallScheduled(bytes32,uint256,address,uint256,bytes,bytes32,uint256), which the timelock emits for each call it queues.
CALL_SCHEDULED = "0x4cf4410cc57040e44862ef0f45f3dd5a5e02db8eb8add648d4b0e236f1d07dca"
# The contract that forge sends each CREATE2 deployment through: the salt, then the initcode.
CREATE2_DEPLOYER = "0x4e59b44847b379578588920ca78fbf26c0b4956c"
ZERO_WORD = "0x" + "0" * 64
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

    def _local(self, *parts):
        """A cast command that reads no chain."""
        try:
            return subprocess.run([self._cast, *parts], check=True, capture_output=True, text=True).stdout.strip()
        except (subprocess.CalledProcessError, OSError):
            raise ValueError(f"cast {parts[0]} failed") from None

    def keccak(self, data):
        return self._local("keccak", data)

    def calldata(self, signature, *args):
        return self._local("calldata", signature, *args)

    def decode(self, signature, data):
        return self._local("decode-calldata", signature, data).splitlines()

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

    def created_code(self, where, initcode):
        """What `initcode` returns when it runs as the code of `where` over empty storage."""
        block = "latest" if self.block is None else hex(self.block)
        params = [{"to": where, "data": "0x"}, block, {where: {"code": initcode, "state": {}}}]
        return json.loads(self._run("rpc", "--raw", "eth_call", json.dumps(params)))

    def storage(self, to, slot):
        return self._run("storage", to, str(slot), *self._at())

    def receipt(self, tx_hash, field):
        # --async: without it cast waits for a transaction the chain has never seen.
        return self._run("receipt", tx_hash, field, "--async")

    def transaction(self, tx_hash, field):
        return self._run("tx", tx_hash, field)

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
                raise ValueError(f"the RPCs disagree on {name} {' '.join(str(arg)[:66] for arg in args[:2])}")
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


def create2_address(cast, tx_hash):
    """The address that a CREATE2 transaction created, from what it sent. Its receipt has no contract address."""
    if address(cast.transaction(tx_hash, "to")) != CREATE2_DEPLOYER:
        raise ValueError(f"the CREATE2 transaction {tx_hash} was not sent to {CREATE2_DEPLOYER}")
    sent = cast.transaction(tx_hash, "input")
    salt, initcode = sent[2:66], sent[66:]
    preimage = "0xff" + CREATE2_DEPLOYER[2:] + salt + cast.keccak("0x" + initcode)[2:]
    return "0x" + cast.keccak(preimage)[-40:]


def check_receipts(cast, record, errors):
    """The record is a file; the chain is the authority. Each CREATE and CREATE2 must be a mined, successful
    transaction that created the address the record names."""
    for tx in record["transactions"]:
        kind = tx.get("transactionType")
        if kind not in ("CREATE", "CREATE2"):
            continue
        name = tx.get("contractName")
        created = cast.receipt(tx["hash"], "contractAddress") if kind == "CREATE" else create2_address(cast, tx["hash"])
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


def linked(text, references, libraries):
    """The hex of a build's code, without 0x, with each library slot filled."""
    for names in references.values():
        for name, spans in names.items():
            if name not in libraries:
                raise ValueError(f"no recorded address for library {name}")
            for span in spans:
                start = span["start"] * 2
                text = text[:start] + libraries[name][2:] + text[start + span["length"] * 2:]
    return text


def expected_code(artifact, libraries):
    """The artifact's runtime code with library slots linked, and immutable slots and the metadata hash zeroed."""
    deployed_code = artifact["deployedBytecode"]
    text = linked(masked(deployed_code["object"])[2:], deployed_code.get("linkReferences", {}), libraries)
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
    # The compiler writes one value into every place of an immutable.
    for places in artifact["deployedBytecode"].get("immutableReferences", {}).values():
        if len({bytes(actual[span["start"]:span["start"] + span["length"]]) for span in places}) != 1:
            return "an immutable holds another value in one of its places"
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


def core_arguments(config_text, usdc, pool_manager, governance, upgrader):
    """MetaVifi's constructor arguments, its termination bounds inline."""
    numbers = [config_number(config_text, table, key) for table, key in CORE_ARGUMENTS]
    return [usdc, pool_manager, config_number(config_text, "core", "rr_max"), governance, *numbers, upgrader]


def logic_arguments(record, config_text, names):
    """The constructor arguments of each upgradeable logic contract: the addresses of the genesis record and the
    numbers of config.toml. Never a value that the live core answers."""
    core, governance = names["MetaVifi"], names["VifiGovernance"]
    usdc = address(constructor_arguments(record, "VifiUSDC")[1])
    pool_manager = address(constructor_arguments(record, "MetaVifi")[1])
    arguments = dict.fromkeys(UPGRADEABLE, [core])
    arguments["MetaVifi"] = core_arguments(config_text, usdc, pool_manager, governance, names["TimelockController"])
    arguments["VifiUSDC"] = [core, usdc, governance]
    return arguments


def check_logic(cast, root, name, where, arguments, libraries, errors):
    """The code at `where` is what this build's constructor returns there with `arguments`, immutables included.

    The constructor runs in an eth_call as the code of `where`, so it takes `where` for its own address. Every
    argument is one static ABI word.
    """
    onchain = cast.code(where)
    if onchain in ("", "0x", "0x0"):
        errors.append(f"{name} {where} has no code")
        return
    creation = find_artifact(root, name)["bytecode"]
    words = "".join(format(int(value, 16) if isinstance(value, str) else value, "064x") for value in arguments)
    initcode = "0x" + linked(creation["object"][2:], creation.get("linkReferences", {}), libraries) + words
    try:
        built = cast.created_code(where, initcode)
    except ValueError:
        errors.append(f"{name} {where}: the constructor of this build returns no code there. It reverts, or the RPC "
                      "takes no state override")
        return
    actual, expected = masked(onchain), masked(built)
    if len(actual) != len(expected):
        errors.append(f"{name} {where}: code is {len(actual) // 2 - 1} bytes, the build is {len(expected) // 2 - 1}")
    elif actual != expected:
        offset = next(i for i in range(2, len(actual), 2) if actual[i:i + 2] != expected[i:i + 2]) // 2 - 1
        errors.append(f"{name} {where}: code differs from the build at byte {offset}")
    else:
        # The call above proves the immutables. The artifact proves the other bytes with no call to the RPC.
        check_code(cast, root, name, where, libraries, errors)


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


def slot_address(cast, where, slot):
    return "0x" + format(int(cast.storage(where, slot), 16) % 2 ** 160, "040x")


def hook_beacon(cast, factory, getter):
    """The HookBeacon that the factory getter names, or for None the beacon slot of the factory's vpAMM hook."""
    if getter:
        return address(cast.call(factory, f"{getter}()(address)")[0])
    door = address(cast.call(factory, "vpammHook()(address)")[0])
    return slot_address(cast, door, BEACON_SLOT)


def upgrade_holders(cast, names, errors):
    """Each upgradeable contract to the address that names its live logic: its proxy, or a hook's beacon."""
    holders = {name: names[name] for name in PROXIED}
    for hook, getter in HOOKS.items():
        beacon = section(errors, hook, hook_beacon, cast, names["ViFiFactory"], getter)
        if beacon:
            holders[hook] = beacon
    return holders


def live_logic(cast, name, holder):
    if name in HOOKS:
        return address(cast.call(holder, "implementation()(address)")[0])
    return address(slot_address(cast, holder, IMPLEMENTATION_SLOT))


def check_beacon(cast, root, hook, beacon, names, errors):
    """The beacon is a HookBeacon of this build that obeys the core and holds its PoolManager, and the vpAMM one
    lists the hook that the factory names."""
    reasons = []
    check_code(cast, root, "HookBeacon", beacon, {}, reasons)
    if reasons:
        errors.extend(reasons)
        return
    # The code comparison masks the immutables, and the core is who may upgrade the hook.
    core = names["MetaVifi"]
    held = {core, cast.call(core, "poolManager()(address)")[0]}
    check_immutable_addresses(cast, root, "HookBeacon", beacon, held, errors)
    if hook == "vpAMMHook":
        door = address(cast.call(names["ViFiFactory"], "vpammHook()(address)")[0])
        if cast.call(beacon, "isProxy(address)(bool)", door)[0] != "true":
            errors.append(f"factory.vpammHook() is {door}, which the beacon {beacon} does not list")


def linked_libraries(cast, root, logic):
    """Name to address of each library as the core's logic contract at `logic` links it."""
    code = cast.code(logic)
    found = {}
    for libraries in find_artifact(root, "MetaVifi")["deployedBytecode"].get("linkReferences", {}).values():
        for name, spans in libraries.items():
            # The code comparison fails when another place of the same library holds another address.
            start = 2 + 2 * spans[0]["start"]
            found[name] = address("0x" + code[start:start + 40])
    return found


def check_wiring(cast, root, record, names, errors):
    core, factory, keeper = names["MetaVifi"], names["ViFiFactory"], names["VifiKeeper"]
    check_pointer(errors, "core.factory()", cast.call(core, "factory()(address)")[0], factory)
    check_pointer(errors, "core.keeper()", cast.call(core, "keeper()(address)")[0], keeper)
    check_pointer(errors, "core.governance()", cast.call(core, "governance()(address)")[0], names["VifiGovernance"])
    check_pointer(errors, "core vault slot", storage_address(cast, root, core, "vault"), names["VifiUSDC"])
    check_pointer(errors, "keeper.metaVifi()", cast.call(keeper, "metaVifi()(address)")[0], core)
    check_pointer(errors, "keeper.factory()", cast.call(keeper, "factory()(address)")[0], factory)
    check_pointer(errors, "gate.zk()", cast.call(names["OracleGate"], "zk()(address)")[0], names["OracleZk"])
    check_pointer(errors, "zk.gate()", cast.call(names["OracleZk"], "gate()(address)")[0], names["OracleGate"])
    check_pointer(errors, "factory.meta()", cast.call(factory, "meta()(address)")[0], core)
    check_pointer(errors, "factory.oracleGate()", cast.call(factory, "oracleGate()(address)")[0], names["OracleGate"])
    pool_manager = cast.call(core, "poolManager()(address)")[0]
    check_pointer(errors, "keeper.poolManager()", cast.call(keeper, "poolManager()(address)")[0], pool_manager,
                  "the core's is")
    check_pointer(errors, "core.poolManager()", pool_manager, constructor_arguments(record, "MetaVifi")[1])
    usdc = constructor_arguments(record, "VifiUSDC")[1]
    check_pointer(errors, "core.usdc()", cast.call(core, "usdc()(address)")[0], usdc)
    check_pointer(errors, "keeper.usdc()", cast.call(keeper, "usdc()(address)")[0], usdc)
    check_pointer(errors, "vault.asset()", cast.call(names["VifiUSDC"], "asset()(address)")[0], usdc)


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

    A slot holds a 32-byte word. A word below 2**64 is a number. The contracts read here hold no hash and no
    string, so a word at or above 2**160 is an address with bits above it, which a call would drop.
    """
    code = bytes.fromhex(onchain_hex[2:])
    found = set()
    for start, length in immutable_spans(artifact):
        if start + length > len(code):
            raise ValueError(f"{where} is shorter than its immutable slots")
        word = int.from_bytes(code[start:start + length], "big")
        if word >= ADDRESS_CEILING:
            raise ValueError(f"{where} holds an immutable with bits above an address")
        if word >= ADDRESS_FLOOR:
            found.add("0x" + format(word, "040x"))
    return found


def check_immutable_addresses(cast, root, name, where, expected, errors):
    """The addresses a contract holds as immutables are exactly `expected`.

    The code comparison masks immutables and some have no getter, so the values are read out of the deployed code.
    `expected` is built from what other contracts report. A set does not prove which slot holds which value.
    """
    found = immutable_addresses(cast.code(where), find_artifact(root, name), where)
    expected = {address(value) for value in expected}
    for stray in sorted(found - expected):
        errors.append(f"{name} {where} holds {stray} as an immutable, which the wiring does not give it")
    for missing in sorted(expected - found):
        errors.append(f"{name} {where} does not hold {missing} as an immutable")


def check_keeper_immutables(cast, root, names, errors):
    """The authority and every other address immutable of the keeper."""
    core = names["MetaVifi"]
    held = {core, names["ViFiFactory"], names["VifiGovernance"], cast.call(core, "usdc()(address)")[0],
            cast.call(core, "poolManager()(address)")[0], cast.call(names["VifiKeeper"], "permit2()(address)")[0]}
    check_immutable_addresses(cast, root, "VifiKeeper", names["VifiKeeper"], held, errors)


def config_number(config_text, table, key):
    value = read_table(config_text, table).get(key)
    if value is None:
        raise ValueError(f"config.toml has no [{table}] {key}")
    return int(value.strip('"').replace("_", ""))


def check_initialized(cast, where, label, errors, notes):
    """initialize ran. A proxy built without it lets anyone call it. A migration raises the version, and it stays
    raised when an upgrade returns to earlier logic."""
    version = int(cast.storage(where, INITIALIZABLE_SLOT), 16) % 2**64
    if version == 0:
        errors.append(f"{label}'s initialized version is 0, expected 1")
    elif version > 1:
        notes.append(f"{label}'s initialized version is {version}")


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
    """Each proxy is initialized, and only the timelock, the core's upgrader, can replace its logic."""
    core, timelock = names["MetaVifi"], names["TimelockController"]
    for name in PROXIED:
        label = "the proxy" if name == "MetaVifi" else f"the {name} proxy"
        check_initialized(cast, names[name], label, errors, notes)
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


def genesis_events(cast, record, name, where, granted):
    """The events of the recorded `name` since its creation. Genesis grants roles there, so an answer without a
    grant is not complete and proves nothing."""
    created = next(tx["hash"] for tx in record["transactions"]
                   if tx.get("contractName") == name and tx.get("transactionType") == "CREATE")
    logs = cast.logs(where, int(cast.receipt(created, "blockNumber").split()[0], 0))
    if not any(log["topics"][0] == granted for log in logs):
        raise ValueError(f"the RPC gave no role grant of {name} since genesis: its answer is not complete")
    return logs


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
    members, outside = {}, set()
    for log in genesis_events(cast, record, "TimelockController", timelock, TIMELOCK_ROLE_GRANTED):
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
    # Genesis creates the OracleZk proxy, and its creation emits.
    if not any(log["address"] == zk for log in logs):
        raise ValueError("the RPC gave no event of OracleZk since genesis: its answer is not complete")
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


def check_gate_doors(cast, root, names, errors, missing=None):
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
            held = int(actual.split()[0])
            if held != role:
                (errors if held or missing is None else missing).append(
                    f"OracleGate.{door} maps to role {actual}, not the {holder}'s {role}")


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


def check_role_table(cast, root, governance, targets, errors, missing=None):
    """The live role of each selector is the one VifiGovernance.sol of this checkout compiles.

    A binder writes the table once. A function that an upgrade adds, or whose arguments it changes, has a new selector
    with no row, and AccessManager gives such a selector to the Admin with no delay. `targets` maps a binder to the
    address it bound; a binder with no address is skipped. A row that the governance lacks goes to `missing` when the
    caller gives one.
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
            # Role 0, the Admin's, is what a selector with no row has.
            (errors if actual or missing is None else missing).append(
                f"governance maps {contract}.{function} ({selector}) to role {actual}, not the {role} "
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
    members, outside = {}, set()
    for log in genesis_events(cast, record, "VifiGovernance", governance, ROLE_GRANTED):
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


# The planned upgrade --------------------------------------------------------------------------------------------

def parse_upgrades(text):
    """UPGRADE is Name:0xLogic, or Name:0xLogic:0xData for a proxy, comma separated, in the order the calls run.
    Returns name to (logic, data)."""
    upgrades = {}
    for item in text.split(",") if text else []:
        name, *rest = item.split(":")
        if name not in UPGRADEABLE:
            raise ValueError(f"UPGRADE names {name!r}: use {', '.join(UPGRADEABLE)}")
        if name in upgrades:
            raise ValueError(f"UPGRADE names {name} twice")
        if not 1 <= len(rest) <= (1 if name in HOOKS else 2):
            raise ValueError(f"UPGRADE takes {name}:0xLogic" + ("" if name in HOOKS else " or " + name + ":0xLogic:0xData"))
        data = rest[1] if len(rest) == 2 else "0x"
        if not re.fullmatch(r"0x(?:[0-9a-fA-F]{2})*", data):
            raise ValueError(f"the data of {name} is not 0x and whole bytes")
        if data[:10].lower() in UPGRADE_SELECTORS:
            raise ValueError(f"the data of {name} calls another upgrade")
        upgrades[name] = (address(rest[0]), data.lower())
    return upgrades


def timelock_is(cast, timelock, question, operation):
    return cast.call(timelock, f"{question}(bytes32)(bool)", operation)[0] == "true"


def planned_operation(cast, timelock, holders, upgrades):
    """The id and salt of the one scheduleBatch that runs `upgrades` in order, with no value and no predecessor. The
    salt is the first number from 0 whose operation is not done, so the same upgrade can be queued again after it
    ran."""
    calls = [cast.calldata("upgradeTo(address)", logic) if name in HOOKS
             else cast.calldata("upgradeToAndCall(address,bytes)", logic, data)
             for name, (logic, data) in upgrades.items()]
    batch = (f"[{','.join(holders[name] for name in upgrades)}]", f"[{','.join('0' for _ in upgrades)}]",
             f"[{','.join(calls)}]", ZERO_WORD)
    for number in itertools.count():
        salt = "0x" + format(number, "064x")
        operation = cast.call(timelock, "hashOperationBatch(address[],uint256[],bytes[],bytes32,bytes32)(bytes32)",
                              *batch, salt)[0].lower()
        if not timelock_is(cast, timelock, "isOperationDone", operation):
            return operation, salt


def check_pending(cast, record, timelock, watched, planned, errors, notes):
    """No operation but the planned one waits on the timelock with a call to an address in `watched`. A queued
    operation never expires, so it could run after this upgrade. Every other one that waits is noted."""
    calls = {}
    for log in genesis_events(cast, record, "TimelockController", timelock, TIMELOCK_ROLE_GRANTED):
        if log["topics"][0] == CALL_SCHEDULED:
            # The first word of the data is the call's target.
            calls.setdefault(log["topics"][1], []).append("0x" + log["data"][26:66])
    if planned not in calls and timelock_is(cast, timelock, "isOperationPending", planned):
        errors.append(f"the planned operation {planned} waits on the timelock, and the RPC gave no CallScheduled of "
                      "it: its answer is not complete")
    for operation, targets in calls.items():
        if operation == planned or not timelock_is(cast, timelock, "isOperationPending", operation):
            continue
        hit = next((target for target in targets if target in watched), None)
        if hit:
            errors.append(f"operation {operation} waits on the timelock and calls {hit}: cancel it first")
        else:
            notes.append(f"operation {operation} also waits on the timelock and calls {', '.join(targets)}")


def describe_call(cast, root, name, holder, logic, data):
    """One call of the planned batch, its data decoded where the build of `name` has the function."""
    if name in HOOKS:
        return f"call on the {name} beacon {holder}: upgradeTo({logic})"
    text = f"call on the {name} proxy {holder}: upgradeToAndCall({logic}, {data})"
    if data == "0x":
        return text
    functions = find_artifact(root, name).get("methodIdentifiers", {})
    signature = next((entry for entry, selector in functions.items() if "0x" + selector == data[:10]), None)
    if signature is None:
        return f"{text}, and the data names no function of the {name} build"
    return f"{text}, and the data calls {signature} with ({', '.join(cast.decode(signature, data))})"


def check_operation(cast, root, record, names, holders, upgrades, errors, notes):
    """Notes each planned call, the operation and its state, and checks what else waits. Returns whether it is
    ready."""
    timelock = names["TimelockController"]
    for name, (logic, data) in upgrades.items():
        notes.append(describe_call(cast, root, name, holders[name], logic, data))
    planned, salt = planned_operation(cast, timelock, holders, upgrades)
    ready = timelock_is(cast, timelock, "isOperationReady", planned)
    state = "ready to execute" if ready else "not queued"
    if not ready and timelock_is(cast, timelock, "isOperationPending", planned):
        at = cast.call(timelock, "getTimestamp(bytes32)(uint256)", planned)[0].split()[0]
        state = f"queued, ready at unix time {at}"
    notes.append(f"planned operation {planned}, salt {salt}: {state}")
    watched = {holders[name] for name in upgrades} | {timelock}
    check_pending(cast, record, timelock, watched, planned, errors, notes)
    return ready


def check_release_layouts(root, forge, commit, errors, notes):
    """The build's storage layout only appends to the layout of the genesis commit and of every later release in
    this checkout's history, so also to the one that the live logic has."""
    releases = git(root, "tag", "--list", "v*", "--contains", commit, "--merged", "HEAD")[1].split()
    current = layout.build(root, forge)
    for ref in [commit, *releases]:
        code, text = git(root, "show", f"{ref}:{layout.BASELINE}")
        if code:
            raise ValueError(f"{ref} has no {layout.BASELINE}, so its layout cannot be compared")
        errors.extend(f"storage layout against {ref}: {change}" for change in layout.compare(json.loads(text), current))
    notes.append(f"storage layout compared with {', '.join([commit, *releases])}: logic deployed from another commit, "
                 "such as a release candidate, is not covered")
    if not releases:
        notes.append("no release tag of this checkout holds the genesis commit: if a release is live, run git fetch "
                     "--tags first")


def section(errors, label, function, *args):
    """Run one group of checks. A failed chain read there is an error to report, not a reason to hide the rest."""
    try:
        return function(*args)
    except ValueError as error:
        errors.append(f"{label}: {error}")


def verify(root, chain, cast, supplied=None, adapter=None, broadcast=None, config_path="config.toml",
           replay_events=False, notes=None, upgrade="", forge="forge"):
    """Returns the errors and the names of the recorded contracts. Facts the operator reads, such as the live
    delays, are appended to `notes` and are never errors."""
    root = Path(root)
    errors = []
    notes = [] if notes is None else notes
    upgrades = parse_upgrades(upgrade)
    record = read_record(broadcast or root / "broadcast", chain)
    check_record_source(root, record)
    check_complete(record, chain)
    names = deployed(record)
    if cast.chain_id() != chain:
        raise ValueError("RPC chain does not match CHAIN_ID")
    holders = upgrade_holders(cast, names, errors)
    # From here each logic name means the planned logic contract, or without one the live logic contract.
    for name, holder in holders.items():
        live = section(errors, name, live_logic, cast, name, holder)
        if live is None:
            continue
        at = CODE_AT.get(name, name)
        if live != names[at]:
            notes.append(f"{name} runs {live}, which genesis did not create")
        if name in upgrades:
            if upgrades[name][0] == live:
                errors.append(f"{name} already runs {live}")
            live = upgrades[name][0]
        names[at] = live
    names.update(section(errors, "libraries", linked_libraries, cast, root, names[IMPLEMENTATION]) or {})
    libraries = {name: names[name] for name in LIBRARIES}
    for name in LIBRARIES:
        section(errors, name, check_code, cast, root, name, names[name], libraries, errors, names[name])
    for name in CONTRACTS:
        if name not in UPGRADEABLE:
            section(errors, name, check_code, cast, root, name, names[name], libraries, errors)
    config_text = (root / config_path).read_text(encoding="utf-8")
    arguments = section(errors, "constructor arguments", logic_arguments, record, config_text, names) or {}
    for name in arguments:
        section(errors, name, check_logic, cast, root, name, names[CODE_AT.get(name, name)], arguments[name],
                libraries, errors)
    for hook in HOOKS:
        if hook in holders:
            section(errors, f"{hook} beacon", check_beacon, cast, root, hook, holders[hook], names, errors)
    for name in PROXIED:
        section(errors, f"{name} proxy", check_code, cast, root, "ERC1967Proxy", names[name], libraries, errors)
    section(errors, "receipts", check_receipts, cast, record, errors)
    section(errors, "wiring", check_wiring, cast, root, record, names, errors)
    section(errors, "pinned addresses", check_pins, cast, root, chain, names, errors, notes)
    section(errors, "VifiKeeper", check_keeper_immutables, cast, root, names, errors)
    section(errors, "roles", check_roles, cast, record, names["VifiGovernance"], config_text, chain, errors)
    ready = False
    if upgrades and set(upgrades) <= set(holders):
        notes.append(f"checkout: {git(root, 'describe', '--tags', '--always', '--dirty')[1]}")
        ready = section(errors, "planned operation", check_operation, cast, root, record, names, holders, upgrades,
                        errors, notes)
        section(errors, "storage layout", check_release_layouts, root, forge, record["commit"], errors, notes)
    # The Admin may map a new function until the upgrade runs, so a missing row is a note until it is ready.
    missing = errors if ready or not upgrades else notes
    targets = {binder: names[name] for binder, name in BINDERS.items()}
    section(errors, "role table", check_role_table, cast, root, names["VifiGovernance"], targets, errors, missing)
    section(errors, "gate doors", check_gate_doors, cast, root, names, errors, missing)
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
    parser.add_argument("--upgrade", default="", help="check the planned upgrade: Name:0xLogic[:0xData],...")
    parser.add_argument("--forge", default="forge", help="reads the storage layout with --upgrade")
    for flag in ("core", "keeper", "oracle-gate", "lp-vault", "governance", "adapter"):
        parser.add_argument(f"--{flag}", default="")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    supplied = {key: getattr(args, key) for key in ("core", "keeper", "oracle_gate", "lp_vault", "governance")}
    try:
        cast = chain_reader(args.chain, args.cast, args.rpc, args.log_query_size)
        notes = []
        errors, names = verify(root, args.chain, cast, supplied, args.adapter, args.broadcast_dir or None,
                               replay_events=args.replay_events, notes=notes, upgrade=args.upgrade,
                               forge=args.forge)
    except (ValueError, KeyError, TypeError, OSError) as error:
        parser.exit(1, f"error: {error}\n")
    for note in notes:
        print(f"note: {note}")
    for error in errors:
        print(f"error: {error}", file=sys.stderr)
    if errors:
        return 1
    planned = f", with the planned logic of {', '.join(parse_upgrades(args.upgrade))}" if args.upgrade else ""
    print(f"verified {len(names)} contracts, the wiring, the pinned addresses and the roles on chain {args.chain}"
          f"{planned}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
