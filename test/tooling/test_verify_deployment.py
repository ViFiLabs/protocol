"""The deployment verifier must accept the recorded, built contracts and refuse everything else."""

import copy
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import verify_deployment as vd

CHAIN = 84532


def addr(n):
    # A fixed high part keeps every address above 2**64, as a real one is, so the immutable readback sees it.
    return "0x" + format((0xA1B2C3 << 96) | n, "040x")


DEPLOYER = addr(0xDE9)
USDC = addr(0xC0)
HOLDERS = {"admin": addr(0xA1), "owner": addr(0xA2), "curator": addr(0xA3), "allocator": addr(0xA4), "guardian": addr(0xA5)}
ROLE_IDS = {"ADMIN_ROLE": 0, "OWNER_ROLE": 4, "CURATOR_ROLE": 1, "ALLOCATOR_ROLE": 2, "GUARDIAN_ROLE": 3}
NAMES = {name: addr(0x1000 + i) for i, name in enumerate(vd.LIBRARIES + vd.CONTRACTS)}


def fake_keccak(data):
    """Stands in for keccak-256, which Python lacks. The fake chain and the record both derive from it."""
    return "0x" + hashlib.sha256(bytes.fromhex(data[2:])).hexdigest()


# The ssAMM and VARQ logic contracts are CREATE2 deployments, so their addresses follow from what was sent.
CREATE2_SALT = "11" * 32
CREATE2_INPUTS = {name: "0x" + CREATE2_SALT + name.encode().hex() for name in vd.HOOK_BUILDS}
NAMES.update({name: "0x" + fake_keccak("0xff" + vd.CREATE2_DEPLOYER[2:] + CREATE2_SALT
                                       + fake_keccak("0x" + sent[66:])[2:])[-40:]
              for name, sent in CREATE2_INPUTS.items()})
# The core, the gate, OracleZk and the vault are proxies. NAMES holds the logic contract behind each.
CORE, GATE, ZK, VAULT = addr(0x3001), addr(0x3002), addr(0x3003), addr(0x3004)
LOGIC, TIMELOCK = NAMES["MetaVifi"], NAMES["TimelockController"]
PROXIES = {CORE: "MetaVifi", GATE: "OracleGate", ZK: "OracleZk", VAULT: "VifiUSDC"}
TIMELOCK_IDS = {"PROPOSER_ROLE": "0x" + "01" * 32, "EXECUTOR_ROLE": "0x" + "02" * 32,
                "CANCELLER_ROLE": "0x" + "03" * 32}
VAULT_SLOT, VAULT_OFFSET = 7, 4
# Genesis creates one beacon per hook kind, and the vpAMM one deploys the door the factory names.
BEACONS = (addr(0x2B1), addr(0x2B2), addr(0x2B3))
VPAMM_BEACON, DOOR = BEACONS[2], addr(0xD008)
SSAMM_BEACON, VARQ_BEACON = BEACONS[0], BEACONS[1]
BEACON_HOOKS = {SSAMM_BEACON: "ssAMMHook", VARQ_BEACON: "VARQHook", VPAMM_BEACON: "vpAMMHook"}
# Stand-ins for the pinned third-party addresses, written into the checkout's Addresses.sol so the tool reads them
# there. PM and RECLAIM are Base Sepolia's, MAINNET_* are Base's, and Permit2 is one address on both.
PSM3, SUSDS = addr(0x95), addr(0x5D5)
PM, PERMIT2, RECLAIM = addr(0x9A), addr(0x9B), addr(0x9C)
MAINNET_USDC, MAINNET_PM, MAINNET_RECLAIM = addr(0xC1), addr(0x9D), addr(0x9E)
ADDRESSES_SOL = (
    "library Addresses {\n"
    f"    address internal constant PSM3 = {PSM3};\n"
    f"    address internal constant SUSDS = {SUSDS};\n"
    f"    address internal constant USDC = {MAINNET_USDC};\n"
    f"    address internal constant POOL_MANAGER = {MAINNET_PM};\n"
    f"    address internal constant PERMIT2 = {PERMIT2};\n"
    f"    address internal constant RECLAIM_VERIFIER = {MAINNET_RECLAIM};\n"
    f"    address internal constant POOL_MANAGER_BASE_SEPOLIA = {PM};\n"
    f"    address internal constant RECLAIM_VERIFIER_BASE_SEPOLIA = {RECLAIM};\n"
    "}\n"
)
# The core's numbers as CONFIG gives them, in the order their slots follow the five address slots. The two grace
# window bounds are read by the constructor only, so the core's code has no slot for them.
LIMITS = {"i_rrMax": 1_500_000_000_000_000_000, "i_pauseMax": 604_800, "i_defendWindow": 86_400,
          "i_defendCapBps": 2_500, "i_thetaMinFloor": 10_000_000_000_000_000,
          "i_thetaMinCeiling": 500_000_000_000_000_000, "i_graceWindow": 604_800, "i_pendingLossWindow": 604_800}
CONSTRUCTOR_ONLY = ("i_graceWindowFloor", "i_graceWindowCeiling")
# Immutable slots per build. Every other build has one slot, which holds its own address.
IMMUTABLE_SLOTS = {"MetaVifi": 5 + len(LIMITS), "OracleGate": 4, "OracleZk": 3, "VifiKeeper": 6, "VifiUSDC": 8,
                   "HookBeacon": 4, "ssAMMHook": 3, "VARQHook": 4, "vpAMMHook": 3}
CURRENCY = "0x" + "c1" * 32
CONFIG = (
    f"[governance.{CHAIN}]\n"
    + "".join(f'{key} = "{value}"\n' for key, value in HOLDERS.items())
    + f'[upgrade.{CHAIN}]\ndelay = "3600"\n'
    + '[ayc.ramp]\ninitial_bps = 500\nstep_bps    = 500\nceiling_bps = 4_000\nwindow      = 604_800\n'
    + '[vault_epochs]\ncooldown_seconds = 604800\nepoch_length_seconds = 1209600\n'
    + '[core]\nrr_max = "1500000000000000000"\n'
    + '[governance.windows]\npause_max           = 604800\ndefend_window = 86400\npending_loss_window = 604800\n'
    + '[governance.caps]\ndefend_cap_bps = 2_500\n'
    + '[termination]\ntheta_min_floor = "10000000000000000"\ntheta_min_ceiling = "500000000000000000"\n'
    + 'grace_window = 604800\ngrace_window_floor = 86400\ngrace_window_ceiling = 2592000\n'
)


# A cut of the role table VifiGovernance.sol compiles, written into the fake checkout: binder -> function -> role.
ROLE_TABLE = {
    "bindMetaVifi": {"setVault": "ADMIN_ROLE", "collectManagerFee": "OWNER_ROLE", "listAdapter": "CURATOR_ROLE",
                     "pushToHub": "ALLOCATOR_ROLE", "deployIdle": "ALLOCATOR_ROLE", "pause": "GUARDIAN_ROLE"},
    "bindKeeper": {"createCurrency": "CURATOR_ROLE", "addDepth": "ALLOCATOR_ROLE"},
    "bindVault": {"setFees": "OWNER_ROLE", "setEpochTiming": "CURATOR_ROLE"},
}
# Selector -> (build, function, role constant) for each row of that table.
SELECTORS = {0x2000 + i: row for i, row in enumerate(
    (vd.BINDERS[binder], function, role) for binder, table in ROLE_TABLE.items() for function, role in table.items())}
TARGETS = {"MetaVifi": CORE, "VifiKeeper": NAMES["VifiKeeper"], "VifiUSDC": VAULT}


def write_governance_source(root):
    lines = ["contract VifiGovernance {"]
    for binder, table in ROLE_TABLE.items():
        lines.append(f"    function {binder}(address target) external onlyAuthorized {{")
        for role in dict.fromkeys(table.values()):
            functions = [function for function, held in table.items() if held == role]
            array = role.split("_")[0].lower() + "Selectors"
            lines.append(f"        bytes4[] memory {array} = new bytes4[]({len(functions)});")
            lines += [f"        {array}[{i}] = {vd.BINDERS[binder]}.{function}.selector;"
                      for i, function in enumerate(functions)]
            lines.append(f"        _bind(target, {array}, {role});")
        lines.append("    }")
    lines.append("    function _bind(address target, bytes4[] memory selectors, uint64 role) internal {}")
    lines.append("}")
    (root / "src").mkdir(exist_ok=True)
    (root / vd.GOVERNANCE_SOURCE).write_text("\n".join(lines) + "\n", encoding="utf-8")


def layout_of(*labels):
    """A storage layout of the core with one uint256 per label, in the form of tooling/storage_layout.json."""
    word = {"type": "uint256", "encoding": "inplace", "bytes": 32}
    rows = [{"label": label, "slot": slot, "offset": 0, "type": word} for slot, label in enumerate(labels)]
    return {"MetaVifi": {"storage": rows, "namespaces": {}}}


def git(cwd, *args):
    cmd = ["git", "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", *args]
    return subprocess.run(cmd, cwd=cwd, check=True, capture_output=True, text=True, encoding="utf-8").stdout.strip()


def slots(name):
    return IMMUTABLE_SLOTS.get(name, 1)


def build_code(name):
    """Runtime code: a tag, the 32-byte immutable slots, a 20-byte link slot, a tail."""
    return bytes([len(name)]) + name.encode().ljust(16, b"\x00") + bytes(32 * slots(name)) + bytes(20) + b"\xbb" * 8


def immutable_words(name, where, usdc=USDC, pm=PM, permit2=PERMIT2):
    """What each immutable slot of a correctly deployed contract holds."""
    governance = NAMES["VifiGovernance"]
    values = {
        "MetaVifi": [governance, usdc, pm, TIMELOCK, where, *LIMITS.values()],
        "OracleGate": [governance, CORE, pm, where],
        "OracleZk": [CORE, pm, where],
        # The core, its PoolManager, then the kind and the permission bits, which are numbers.
        "HookBeacon": [CORE, pm, 3, 0x2A88],
        # The PoolManager, the core and the logic's own address, and the VARQ hook's USDC.
        "ssAMMHook": [pm, CORE, where],
        "VARQHook": [pm, CORE, usdc, where],
        "vpAMMHook": [pm, CORE, where],
        "VifiKeeper": [pm, CORE, NAMES["ViFiFactory"], permit2, usdc, governance],
        # The asset twice (the ERC-4626 base and the vault's own), the core, the governance, the PoolManager, the
        # logic's own address, then a decimals count and a hash, which are not addresses.
        "VifiUSDC": [usdc, usdc, CORE, governance, pm, where, 6, (1 << 200) | 5],
    }.get(name, [where])
    return [int(value, 16) if isinstance(value, str) else value for value in values]


def core_ast():
    """The immutable declarations of the core. Slot i of the fake build is AST id i + 1, and the fifth slot is the
    upgrade guard's address, which another source file declares."""
    declared = [(1, "i_governance", "address"), (2, "usdc", "contract IERC20"), (3, "poolManager", "contract IPoolManager"),
                (4, "i_upgrader", "address")]
    declared += [(6 + i, name, "uint256") for i, name in enumerate(LIMITS)]
    declared += [(90 + i, name, "uint256") for i, name in enumerate(CONSTRUCTOR_ONLY)]
    return {"nodeType": "SourceUnit", "nodes": [{"nodeType": "ContractDefinition", "nodes": [
        {"nodeType": "VariableDeclaration", "mutability": "immutable", "id": ident, "name": name,
         "typeDescriptions": {"typeString": kind}} for ident, name, kind in declared]}]}


def artifact(name):
    code = build_code(name)
    text = "0x" + code.hex()
    link = {}
    if name == "MetaVifi":
        start = 1 + 16 + 32 * slots(name)
        placeholder = "__$" + "ab" * 17 + "$__"
        text = text[:2 + 2 * start] + placeholder + text[2 + 2 * (start + 20):]
        link = {"src/lib/AycLib.sol": {"AycLib": [{"start": start, "length": 20}]}}
    out = {"deployedBytecode": {"object": text, "linkReferences": link,
                                "immutableReferences": {str(i + 1): [{"start": 17 + 32 * i, "length": 32}]
                                                        for i in range(slots(name))}}}
    if name == "OracleGate":
        doors = vd.CURATED_GATE_DOORS + vd.GUARDIAN_GATE_DOORS
        out["methodIdentifiers"] = {f"{door}(bytes32)": format(0x1000 + i, "08x") for i, door in enumerate(doors)}
        out["methodIdentifiers"]["zk()"] = "deadbeef"
    if name in TARGETS:
        out["methodIdentifiers"] = {f"{function}(uint256)": format(selector, "08x")
                                    for selector, (build, function, _) in SELECTORS.items() if build == name}
    if name == "MetaVifi":
        out["ast"] = core_ast()
        out["storageLayout"] = {"storage": [{"label": "x", "slot": "0", "offset": 0},
                                            {"label": "vault", "slot": str(VAULT_SLOT), "offset": VAULT_OFFSET}]}
    return out


def onchain_code(name, where, **pins):
    """What the deployed contract holds: the build with its immutable slots filled in and the link patched."""
    code = bytearray(build_code(name))
    for i, word in enumerate(immutable_words(name, where, **pins)):
        code[17 + 32 * i:49 + 32 * i] = word.to_bytes(32, "big")
    if name == "MetaVifi":
        link = 17 + 32 * slots(name)
        code[link:link + 20] = bytes.fromhex(NAMES["AycLib"][2:])
    return "0x" + code.hex()


# The name of the build behind each upgradeable contract, where the fixtures keep its address.
CODE_NAME = {name: name for name in vd.UPGRADE_KINDS}


class FakeCast:
    def __init__(self):
        self.codes = {where: onchain_code(name, where) for name, where in NAMES.items()}
        self.codes.update({where: onchain_code("ERC1967Proxy", where) for where in PROXIES})
        self.codes.update({where: onchain_code("HookBeacon", where) for where in BEACONS})
        self.beacon_logic = {beacon: NAMES[hook] for beacon, hook in BEACON_HOOKS.items()}
        self.door_listed = True
        # Logic address to what its upgradeId() answers.
        self.upgrade_ids = {NAMES[CODE_NAME.get(name, name)]: [str(kind), CORE, NAMES[CODE_NAME.get(name, name)]]
                            for name, kind in vd.UPGRADE_KINDS.items() if kind is not None}
        # Operation id to "waiting", "ready" or "done". An id it lacks is unset.
        self.operations = {}
        self.sent = {tx_hash(name): {"to": vd.CREATE2_DEPLOYER, "input": sent}
                     for name, sent in CREATE2_INPUTS.items()}
        self.members = {(role, HOLDERS[key]) for role, key in zip(ROLE_IDS.values(), HOLDERS)}
        self.pointers = {
            ("core", "factory()(address)"): NAMES["ViFiFactory"],
            ("core", "keeper()(address)"): NAMES["VifiKeeper"],
            ("core", "governance()(address)"): NAMES["VifiGovernance"],
            ("core", "usdc()(address)"): USDC,
            ("core", "poolManager()(address)"): PM,
            ("keeper", "metaVifi()(address)"): CORE,
            ("keeper", "factory()(address)"): NAMES["ViFiFactory"],
            ("keeper", "poolManager()(address)"): PM,
            ("keeper", "permit2()(address)"): PERMIT2,
            ("keeper", "usdc()(address)"): USDC,
            ("factory", "vpammHook()(address)"): DOOR,
            ("factory", "meta()(address)"): CORE,
            ("factory", "oracleGate()(address)"): GATE,
            ("gate", "zk()(address)"): ZK,
            ("zk", "gate()(address)"): GATE,
            ("hook", "metaVifi()(address)"): CORE,
            ("hook", "poolManager()(address)"): PM,
            ("vault", "asset()(address)"): USDC,
            ("vault", "name()(string)"): '"ViFi USDC"',
            ("vault", "symbol()(string)"): '"vifiUSDC"',
            ("core", "upgrader()(address)"): TIMELOCK,
        }
        self.implementation = LOGIC
        self.initialized = 1
        # The same two reads of the oracle and vault proxies.
        self.oracle_logic = {GATE: NAMES["OracleGate"], ZK: NAMES["OracleZk"], VAULT: NAMES["VifiUSDC"]}
        self.oracle_initialized = {GATE: 1, ZK: 1, VAULT: 1}
        self.epoch_timing = [604_800, 1_209_600]
        self.ramp = [500, 500, 4_000, 604_800]
        self.min_delay = 3600
        anyone_but = [("PROPOSER_ROLE", "owner"), ("EXECUTOR_ROLE", "guardian"), ("CANCELLER_ROLE", "owner"),
                      ("CANCELLER_ROLE", "guardian")]
        self.timelock_members = {(TIMELOCK_IDS[role], HOLDERS[key]) for role, key in anyone_but}
        self.timelock_members.add((vd.DEFAULT_ADMIN_ROLE, TIMELOCK))
        # Genesis: the deploy key is admin only while it adds the second canceller.
        self.timelock_events = [timelock_grant(role, account) for role, account in sorted(self.timelock_members)]
        self.timelock_events += [timelock_grant(vd.DEFAULT_ADMIN_ROLE, DEPLOYER),
                                 timelock_revoke(vd.DEFAULT_ADMIN_ROLE, DEPLOYER)]
        self.vault_word = int(VAULT, 16) << (8 * VAULT_OFFSET)
        self.chain = CHAIN
        # None maps every gate door to the role it should hold; a number maps every door to that role.
        self.selector_role = None
        # (target, function) pairs that the live role table has no row for.
        self.unmapped = set()
        # The Curator role's execution delay as the governance reports it. The config holds none.
        self.curator_delay = 0
        # A scheduled change of that delay: the value it moves to and the unix time it takes effect (0: none).
        self.pending_delay, self.pending_effect = 0, 0
        self.grant_delay = 0
        self.now = 1_000
        self.guardian_door_role = ROLE_IDS["GUARDIAN_ROLE"]
        self.receipts = {}
        self.block = None
        # Genesis: the deploy key holds every role, then hands each one to its configured holder.
        self.events = [grant(role, DEPLOYER) for role in ROLE_IDS.values()]
        self.events += [grant(role, HOLDERS[key]) for role, key in zip(ROLE_IDS.values(), HOLDERS)]
        self.events += [revoke(role, DEPLOYER) for role in ROLE_IDS.values()]
        self.receipt_events = {}
        # ProofRequestBound events, and the verifier each currency's live request names.
        self.zk_events = []
        self.verifiers = {}

    def set_pins(self, usdc=USDC, pm=PM, permit2=PERMIT2):
        """Deploy the contracts that hold these three addresses over them, consistently."""
        for key, value in ((("core", "usdc()(address)"), usdc), (("keeper", "usdc()(address)"), usdc),
                           (("vault", "asset()(address)"), usdc), (("core", "poolManager()(address)"), pm),
                           (("keeper", "poolManager()(address)"), pm), (("hook", "poolManager()(address)"), pm),
                           (("keeper", "permit2()(address)"), permit2)):
            self.pointers[key] = value
        for name in ("MetaVifi", "VifiKeeper", "VifiUSDC", "OracleGate", "OracleZk", "ssAMMHook", "VARQHook",
                     "vpAMMHook"):
            self.codes[NAMES[name]] = onchain_code(name, NAMES[name], usdc=usdc, pm=pm, permit2=permit2)
        self.codes.update({where: onchain_code("HookBeacon", where, pm=pm) for where in BEACONS})

    def chain_id(self):
        return self.chain

    def block_time(self):
        return self.now

    def block_number(self):
        return 100

    def logs(self, where, from_block):
        assert from_block == 7
        return {NAMES["VifiGovernance"]: self.events, ZK: self.zk_events,
                TIMELOCK: self.timelock_events}[where.lower()]

    def receipt_logs(self, tx_hash):
        return self.receipt_events.get(tx_hash, [])

    def code(self, to):
        return self.codes.get(to.lower(), "0x")

    def transaction(self, tx_hash, field):
        if tx_hash not in self.sent:
            raise ValueError("chain read failed: cast tx")
        return self.sent[tx_hash][field]

    def keccak(self, data):
        return fake_keccak(data)

    def calldata(self, signature, *args):
        return "0x" + f"{signature}{args}".encode().hex()

    def operation(self, *batch):
        """The id this fake timelock gives a batch."""
        return fake_keccak("0x" + json.dumps(batch).encode().hex())

    def receipt(self, tx_hash, field):
        if tx_hash not in self.receipts:
            raise ValueError("chain read failed: cast receipt")
        return self.receipts[tx_hash][field]

    def storage(self, to, slot):
        if str(slot) == vd.BEACON_SLOT:
            assert to.lower() == DOOR
            return "0x" + VPAMM_BEACON[2:].rjust(64, "0")
        if to.lower() in self.oracle_logic:
            if str(slot) == vd.INITIALIZABLE_SLOT:
                return hex(self.oracle_initialized[to.lower()])
            assert str(slot) == vd.IMPLEMENTATION_SLOT
            return "0x" + self.oracle_logic[to.lower()][2:].rjust(64, "0")
        assert to.lower() == CORE
        if str(slot) == vd.INITIALIZABLE_SLOT:
            return hex(self.initialized)
        if str(slot).isdigit() and vd.RAMP_SLOT <= int(slot) < vd.RAMP_SLOT + len(self.ramp):
            return hex(self.ramp[int(slot) - vd.RAMP_SLOT])
        if str(slot) == vd.IMPLEMENTATION_SLOT:
            return "0x" + self.implementation[2:].rjust(64, "0")
        assert int(slot) == VAULT_SLOT
        return hex(self.vault_word)

    def call(self, to, signature, *args):
        to = to.lower()
        if signature.endswith("_ROLE()(uint64)"):
            return [str(ROLE_IDS[signature.split("(")[0]])]
        if signature == "hasRole(uint64,address)(bool,uint32)":
            delay = self.curator_delay if int(args[0]) == ROLE_IDS["CURATOR_ROLE"] else 0
            return ["true" if (int(args[0]), args[1].lower()) in self.members else "false", str(delay)]
        if signature == "getAccess(uint64,address)(uint48,uint32,uint32,uint48)":
            # cast prints a large number with its scientific form beside it.
            return ["1", f"{self.curator_delay} [{self.curator_delay:e}]", str(self.pending_delay), str(self.pending_effect)]
        if signature == "getRoleGrantDelay(uint64)(uint32)":
            return [str(self.grant_delay)]
        if signature == "proofRequests(bytes32)(address,string,bytes32)":
            return [self.verifiers[args[0]], '"https://source.example/"', "0x" + "00" * 32]
        if signature == "getTargetFunctionRole(address,bytes4)(uint64)":
            if self.selector_role is not None:
                return [str(self.selector_role)]
            if int(args[1], 16) in SELECTORS:
                build, function, role = SELECTORS[int(args[1], 16)]
                assert args[0].lower() == TARGETS[build]
                return ["0" if (TARGETS[build], function) in self.unmapped else str(ROLE_IDS[role])]
            doors = vd.CURATED_GATE_DOORS + vd.GUARDIAN_GATE_DOORS
            door = doors[int(args[1], 16) - 0x1000]
            if door in vd.GUARDIAN_GATE_DOORS:
                return [str(self.guardian_door_role)]
            return [str(ROLE_IDS["CURATOR_ROLE"])]
        if signature == "upgradeId()(uint8,address,address)":
            if to not in self.upgrade_ids:
                raise ValueError("chain read failed: cast call")
            return self.upgrade_ids[to]
        if to in self.beacon_logic:
            if signature == "implementation()(address)":
                return [self.beacon_logic[to]]
            assert (to, signature, args) == (VPAMM_BEACON, "isProxy(address)(bool)", (DOOR,))
            return ["true" if self.door_listed else "false"]
        if to == TIMELOCK:
            if signature.startswith("hashOperationBatch("):
                return [self.operation(*args)]
            states = {"isOperationDone(bytes32)(bool)": ("done",), "isOperationReady(bytes32)(bool)": ("ready",),
                      "isOperationPending(bytes32)(bool)": ("waiting", "ready")}
            if signature in states:
                return ["true" if self.operations.get(args[0]) in states[signature] else "false"]
            if signature == "getTimestamp(bytes32)(uint256)":
                return ["1700000000 [1.7e9]"]
            if signature == "getMinDelay()(uint256)":
                return [f"{self.min_delay} [{self.min_delay:e}]"]
            if signature == "hasRole(bytes32,address)(bool)":
                return ["true" if (args[0], args[1].lower()) in self.timelock_members else "false"]
            return [TIMELOCK_IDS[signature.split("(")[0]]]
        if signature == "epochTiming()(uint64,uint64)":
            assert to == VAULT
            return [f"{value} [{value:e}]" for value in self.epoch_timing]
        if to == NAMES["ViFiFactory"] and signature in ("ssammBeacon()(address)", "varqBeacon()(address)"):
            return [SSAMM_BEACON if signature.startswith("ssamm") else VARQ_BEACON]
        holder = {CORE: "core", NAMES["VifiKeeper"]: "keeper", NAMES["ViFiFactory"]: "factory",
                  GATE: "gate", VAULT: "vault", ZK: "zk",
                  NAMES["vpAMMHook"]: "hook"}.get(to)
        if holder is None:
            raise ValueError("chain read failed: cast call")
        return [self.pointers[(holder, signature)]]


def tx_hash(name):
    return "0x" + name.encode().hex().ljust(64, "0")


def event(topic, role, account, tx):
    return {"address": NAMES["VifiGovernance"], "topics": [topic, "0x" + format(role, "064x"), "0x" + account[2:].rjust(64, "0")],
            "data": "0x", "transactionHash": tx}


def grant(role, account, tx=tx_hash("VifiGovernance")):
    return event(vd.ROLE_GRANTED, role, account, tx)


def revoke(role, account, tx=tx_hash("VifiGovernance")):
    return event(vd.ROLE_REVOKED, role, account, tx)


def timelock_log(topic, role, account, tx):
    return {"address": TIMELOCK, "topics": [topic, role, "0x" + account[2:].rjust(64, "0")],
            "data": "0x", "transactionHash": tx}


def timelock_grant(role, account, tx=tx_hash("TimelockController")):
    return timelock_log(vd.TIMELOCK_ROLE_GRANTED, role, account, tx)


def timelock_revoke(role, account, tx=tx_hash("TimelockController")):
    return timelock_log(vd.TIMELOCK_ROLE_REVOKED, role, account, tx)


def make_record(commit):
    chain = {"from": DEPLOYER, "chainId": "0x14a34"}
    txs = []
    for name in ("VifiGovernance", "MetaVifi", "ERC1967Proxy", "TimelockController", "vpAMMHook", "ViFiFactory",
                 "VifiKeeper", "OracleZk"):
        core_proxy = name == "ERC1967Proxy"
        txs.append({"hash": tx_hash(name), "transactionType": "CREATE", "contractName": name,
                    "contractAddress": CORE if core_proxy else NAMES[name],
                    "arguments": [LOGIC, "0x"] if core_proxy else ["x"], "transaction": chain})
    txs.append({"hash": tx_hash("VifiUSDC"), "transactionType": "CREATE", "contractName": "VifiUSDC",
                "contractAddress": NAMES["VifiUSDC"], "arguments": [CORE, USDC, NAMES["VifiGovernance"]],
                "transaction": chain})
    txs.append({"hash": tx_hash("VaultProxy"), "transactionType": "CREATE", "contractName": "ERC1967Proxy",
                "contractAddress": VAULT, "arguments": [NAMES["VifiUSDC"], "0x"], "transaction": chain})
    txs.append({"hash": tx_hash("OracleGate"), "transactionType": "CREATE", "contractName": "OracleGate",
                "contractAddress": NAMES["OracleGate"], "arguments": ["x"], "transaction": chain})
    # The gate proxy's initialize creates the OracleZk proxy.
    txs.append({"hash": tx_hash("GateProxy"), "transactionType": "CREATE", "contractName": "ERC1967Proxy",
                "contractAddress": GATE, "arguments": [NAMES["OracleGate"], "0x"], "transaction": chain,
                "additionalContracts": [{"transactionType": "CREATE", "contractName": "ERC1967Proxy",
                                         "address": ZK}]})
    for i, where in enumerate(BEACONS):
        txs.append({"hash": tx_hash(f"HookBeacon{i}"), "transactionType": "CREATE", "contractName": "HookBeacon",
                    "contractAddress": where, "arguments": ["x"], "transaction": chain})
    txs.append({"hash": tx_hash("door"), "transactionType": "CALL", "contractName": "HookBeacon",
                "contractAddress": VPAMM_BEACON, "arguments": ["x"], "transaction": chain,
                "additionalContracts": [{"transactionType": "CREATE2", "contractName": "BeaconProxy",
                                         "address": DOOR}]})
    for name in vd.HOOK_BUILDS:
        txs.append({"hash": tx_hash(name), "transactionType": "CREATE2", "contractName": name,
                    "contractAddress": NAMES[name], "arguments": ["x"], "transaction": chain})
    libraries = [f"src/lib/{name}.sol:{name}:{NAMES[name]}" for name in vd.LIBRARIES]
    return {"commit": commit, "transactions": txs, "receipts": [{"status": "0x1"} for _ in txs], "pending": [],
            "libraries": libraries}


def receipts(record):
    """A CREATE2 transaction's receipt names no contract."""
    return {tx["hash"]: {"contractAddress": "" if tx["transactionType"] == "CREATE2" else tx["contractAddress"],
                         "status": "true", "blockNumber": "7"}
            for tx in record["transactions"]}


class DeploymentVerifierTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        git(self.root, "init", "-q")
        (self.root / "src").mkdir()
        (self.root / "src" / "A.sol").write_text("contract A {}", encoding="utf-8")
        (self.root / "config.toml").write_text(CONFIG, encoding="utf-8")
        write_governance_source(self.root)
        (self.root / "script" / "helpers").mkdir(parents=True)
        (self.root / "script" / "helpers" / "Addresses.sol").write_text(ADDRESSES_SOL, encoding="utf-8")
        (self.root / "tooling").mkdir()
        (self.root / vd.layout.BASELINE).write_text(json.dumps(layout_of("a")), encoding="utf-8")
        git(self.root, "add", ".")
        git(self.root, "commit", "-q", "-m", "tagged source")
        self.commit = git(self.root, "rev-parse", "--short", "HEAD")
        for name in (*NAMES, "HookBeacon", "ERC1967Proxy"):
            path = self.root / "out" / f"{name}.sol" / f"{name}.json"
            path.parent.mkdir(parents=True)
            path.write_text(json.dumps(artifact(name)), encoding="utf-8")
        self.record = make_record(self.commit)
        self.chain = CHAIN
        self.notes = []
        self.cast = FakeCast()
        self.cast.receipts = receipts(self.record)

    def use_mainnet(self):
        """Move the whole fixture to Base: record, config, chain and the pinned addresses its contracts hold."""
        self.chain = vd.MAINNET_CHAIN_ID
        self.cast.chain = self.chain
        for tx in self.record["transactions"]:
            tx["transaction"]["chainId"] = "0x2105"
            if tx.get("contractName") == "VifiUSDC":
                tx["arguments"][1] = MAINNET_USDC
        self.cast.set_pins(usdc=MAINNET_USDC, pm=MAINNET_PM)
        self.cast.min_delay = 604_800
        config = CONFIG.replace(f"governance.{CHAIN}", "governance.8453").replace(f"upgrade.{CHAIN}", "upgrade.8453")
        (self.root / "config.toml").write_text(config.replace('delay = "3600"', 'delay = "604800"'), encoding="utf-8")

    def write_record(self):
        path = self.root / "broadcast" / vd.GENESIS / str(self.chain) / "run-latest.json"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(self.record), encoding="utf-8")

    def run_verify(self, **kwargs):
        self.write_record()
        kwargs.setdefault("replay_events", True)
        self.notes = kwargs.setdefault("notes", [])
        return vd.verify(self.root, self.chain, self.cast, **kwargs)

    def assertNoted(self, text):
        self.assertTrue(any(text in note for note in self.notes), f"{text!r} not in {self.notes}")

    def assertRefused(self, errors, text):
        self.assertTrue(any(text in error for error in errors), f"{text!r} not in {errors}")

    def test_the_recorded_and_built_deployment_passes(self):
        errors, names = self.run_verify()
        self.assertEqual(errors, [])
        self.assertEqual(names["MetaVifi"], CORE)

    def test_a_proxy_that_was_never_initialized_is_refused(self):
        self.cast.initialized = 0
        self.assertRefused(self.run_verify()[0], "initialized version is 0")

    def test_a_proxy_initialized_with_another_ramp_is_refused(self):
        self.cast.ramp = [500, 500, 10_000, 604_800]
        self.assertRefused(self.run_verify()[0], "ramp's ceiling_bps is 10000")

    def test_a_function_the_live_role_table_does_not_map_is_refused(self):
        for build, function in (("MetaVifi", "listAdapter"), ("VifiKeeper", "addDepth"), ("VifiUSDC", "setFees")):
            with self.subTest(function):
                self.cast.unmapped = {(TARGETS[build], function)}
                errors = self.run_verify()[0]
                self.assertRefused(errors, f"governance maps {build}.{function}")
                self.assertRefused(errors, "setTargetFunctionRole")

    def test_a_table_row_the_build_has_no_function_for_is_refused(self):
        path = self.root / "out" / "VifiKeeper.sol" / "VifiKeeper.json"
        built = json.loads(path.read_text(encoding="utf-8"))
        built["methodIdentifiers"] = {}
        path.write_text(json.dumps(built), encoding="utf-8")
        self.assertRefused(self.run_verify()[0], "the VifiKeeper build has no single createCurrency")

    def test_the_core_input_is_the_proxy_and_not_the_logic_contract(self):
        self.assertRefused(self.run_verify(supplied={"core": LOGIC})[0], "CORE")

    def test_a_proxy_over_another_logic_contract_is_refused(self):
        self.cast.implementation = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], f"MetaVifi {addr(0xBAD)} has no code")

    def test_a_proxy_with_other_code_is_refused(self):
        self.cast.codes[CORE] += "00"
        self.assertRefused(self.run_verify()[0], "ERC1967Proxy")

    def test_an_upgrader_that_is_not_the_timelock_is_refused(self):
        self.cast.pointers[("core", "upgrader()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], "core.upgrader()")

    def test_a_logic_contract_built_over_another_upgrader_is_refused(self):
        code = bytearray.fromhex(self.cast.codes[LOGIC][2:])
        code[17 + 32 * 3:49 + 32 * 3] = int(addr(0xBAD), 16).to_bytes(32, "big")
        self.cast.codes[LOGIC] = "0x" + code.hex()
        self.assertRefused(self.run_verify()[0], "as an immutable")

    def test_a_delay_other_than_the_configured_one_is_refused(self):
        self.cast.min_delay = 60
        self.assertRefused(self.run_verify()[0], "the upgrade delay is 60 s")

    def test_a_short_delay_is_refused_on_mainnet_even_when_configured(self):
        self.use_mainnet()
        self.cast.min_delay = 3600
        config = (self.root / "config.toml").read_text(encoding="utf-8").replace('"604800"', '"3600"')
        (self.root / "config.toml").write_text(config, encoding="utf-8")
        errors = []
        vd.check_upgrade(self.cast, config, vd.MAINNET_CHAIN_ID,
                         {"MetaVifi": CORE, "OracleGate": GATE, "OracleZk": ZK, "VifiUSDC": VAULT,
                          "TimelockController": TIMELOCK,
                          **{f"{name}Implementation": NAMES[name] for name in PROXIES.values()}}, set(), errors, [])
        self.assertRefused(errors, "mainnet minimum")

    def test_a_missing_timelock_role_is_refused(self):
        self.cast.timelock_members.discard((TIMELOCK_IDS["EXECUTOR_ROLE"], HOLDERS["guardian"]))
        self.assertRefused(self.run_verify()[0], "does not hold the timelock's EXECUTOR_ROLE")

    def test_a_deploy_key_left_in_a_timelock_role_is_refused(self):
        self.cast.timelock_members.add((vd.DEFAULT_ADMIN_ROLE, DEPLOYER))
        self.assertRefused(self.run_verify()[0], "the deploy key holds the timelock's DEFAULT_ADMIN_ROLE")

    def test_an_open_executor_role_is_refused(self):
        self.cast.timelock_members.add((TIMELOCK_IDS["EXECUTOR_ROLE"], "0x" + "0" * 40))
        self.assertRefused(self.run_verify()[0], "any account")

    def test_an_extra_proposer_added_outside_genesis_is_refused(self):
        tx = "0x" + "ee" * 32
        self.cast.timelock_events.append(timelock_grant(TIMELOCK_IDS["PROPOSER_ROLE"], addr(0xBAD), tx))
        errors = self.run_verify()[0]
        self.assertRefused(errors, "not a genesis transaction or a Safe execution")
        self.assertRefused(errors, "nothing gives it that role")

    def test_a_grant_and_revoke_outside_genesis_is_still_refused(self):
        tx = "0x" + "ee" * 32
        role = TIMELOCK_IDS["PROPOSER_ROLE"]
        self.cast.timelock_events += [timelock_grant(role, addr(0xBAD), tx), timelock_revoke(role, addr(0xBAD), tx)]
        self.assertRefused(self.run_verify()[0], "not a genesis transaction or a Safe execution")

    def test_operator_inputs_that_match_the_record_pass(self):
        supplied = {"core": CORE.upper().replace("0X", "0x"), "keeper": NAMES["VifiKeeper"],
                    "oracle_gate": GATE, "lp_vault": VAULT, "governance": NAMES["VifiGovernance"]}
        self.assertEqual(self.run_verify(supplied=supplied)[0], [])

    def test_a_look_alike_input_is_refused_even_with_good_code(self):
        look_alike = addr(0xBAD)
        self.cast.codes[look_alike] = onchain_code("VifiKeeper", look_alike)
        errors, _ = self.run_verify(supplied={"keeper": look_alike})
        self.assertRefused(errors, "is not the VifiKeeper in the record")

    def test_the_vault_logic_is_not_the_lp_vault(self):
        errors, _ = self.run_verify(supplied={"lp_vault": NAMES["VifiUSDC"]})
        self.assertRefused(errors, "LP_VAULT")

    def test_a_vault_initialized_with_another_epoch_timing_is_refused(self):
        self.cast.epoch_timing = [604_800, 2_419_200]
        self.assertEqual(self.run_verify()[0], ["the vault's epoch_length_seconds is 2419200, config.toml gives 1209600"])

    def test_the_input_checks_do_not_compare_an_epoch_timing_the_curator_can_retune(self):
        self.cast.epoch_timing = [604_800, 2_419_200]
        self.assertEqual(self.run_verify(replay_events=False)[0], [])

    def test_a_vault_without_a_share_name_or_symbol_is_refused(self):
        self.cast.pointers[("vault", "name()(string)")] = '""'
        self.cast.pointers[("vault", "symbol()(string)")] = '""'
        self.assertEqual(self.run_verify()[0], ["the vault's name() is empty", "the vault's symbol() is empty"])

    def test_a_vault_logic_built_over_another_pool_manager_is_refused(self):
        self.assertForeign("VifiUSDC", 4, PM)

    def test_wrong_lp_vault_is_refused(self):
        errors, _ = self.run_verify(supplied={"lp_vault": addr(0xBAD)})
        self.assertRefused(errors, "LP_VAULT")

    def test_one_changed_byte_in_a_library_is_refused(self):
        where = NAMES["AirlockLib"]
        code = bytearray.fromhex(self.cast.codes[where][2:])
        code[-1] ^= 1
        self.cast.codes[where] = "0x" + code.hex()
        self.assertRefused(self.run_verify()[0], "AirlockLib")

    def test_extra_code_in_a_contract_is_refused(self):
        self.cast.codes[NAMES["VifiKeeper"]] += "60006000fd"
        self.assertRefused(self.run_verify()[0], "code is")

    def test_a_library_that_does_not_hold_its_own_address_is_refused(self):
        where = NAMES["OtcLib"]
        self.cast.codes[where] = onchain_code("OtcLib", addr(0xBAD))
        self.assertRefused(self.run_verify()[0], "own address")

    def test_a_contract_linked_to_the_wrong_library_is_refused(self):
        code = bytearray.fromhex(self.cast.codes[NAMES["MetaVifi"]][2:])
        code[49:69] = bytes.fromhex(addr(0xBAD)[2:])
        self.cast.codes[NAMES["MetaVifi"]] = "0x" + code.hex()
        self.assertRefused(self.run_verify()[0], "MetaVifi")

    def test_a_recorded_contract_without_code_is_refused(self):
        del self.cast.codes[NAMES["OracleGate"]]
        self.assertRefused(self.run_verify()[0], "has no code")

    def test_immutable_values_may_differ(self):
        # The code comparison masks every immutable. The ones the wiring knows are read back separately.
        where = NAMES["VifiGovernance"]
        code = bytearray.fromhex(self.cast.codes[where][2:])
        code[17:49] = b"\x01" * 32
        self.cast.codes[where] = "0x" + code.hex()
        self.assertEqual(self.run_verify()[0], [])

    def test_wiring_to_another_keeper_is_refused(self):
        self.cast.pointers[("core", "keeper()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], "core.keeper()")

    def test_core_bound_to_another_vault_is_refused(self):
        self.cast.vault_word = int(addr(0xBAD), 16) << (8 * VAULT_OFFSET)
        self.assertRefused(self.run_verify()[0], "core vault slot")

    def test_vault_asset_must_match_the_core_asset(self):
        self.cast.pointers[("vault", "asset()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], "vault.asset()")

    def test_gate_doors_must_map_to_the_curator(self):
        self.cast.selector_role = 0
        self.assertRefused(self.run_verify()[0], "maps to role")

    def test_the_anchor_reset_approval_must_map_to_the_guardian(self):
        self.cast.guardian_door_role = ROLE_IDS["CURATOR_ROLE"]
        self.assertRefused(self.run_verify()[0], "OracleGate.approveAnchorReset maps to role")

    def test_a_metadata_hash_from_another_checkout_passes_and_an_opcode_does_not(self):
        def code(op, hash_byte):
            return "0x" + op + "a264697066735822" + hash_byte * 34 + "64736f6c634300081e0033"
        built = {"deployedBytecode": {"object": code("6001", "11")}}
        self.assertIsNone(vd.code_difference(code("6001", "22"), built, {}))
        self.assertIsNotNone(vd.code_difference(code("6002", "22"), built, {}))

    def test_the_input_checks_do_not_replay_the_events(self):
        self.cast.events.append(grant(ROLE_IDS["OWNER_ROLE"], addr(0xBAD)))
        self.cast.logs = None  # a call would raise
        self.assertEqual(self.run_verify(replay_events=False)[0], [])

    def test_no_run_compares_a_curator_delay_with_the_config(self):
        # The config holds no delay: the Owner sets it on the role after genesis. A role at any delay passes
        # in both the genesis run and the per-recipe run.
        self.cast.curator_delay = 86400
        self.assertEqual(self.run_verify()[0], [])
        self.cast.logs = None  # a call would raise
        self.assertEqual(self.run_verify(replay_events=False)[0], [])

    def test_the_input_checks_still_refuse_a_missing_curator(self):
        self.cast.members.discard((ROLE_IDS["CURATOR_ROLE"], HOLDERS["curator"]))
        self.assertRefused(self.run_verify(replay_events=False)[0], "does not hold CURATOR_ROLE")

    def test_an_extra_role_member_from_genesis_is_refused(self):
        self.cast.events.append(grant(ROLE_IDS["OWNER_ROLE"], addr(0xBAD)))
        self.assertRefused(self.run_verify()[0], f"{addr(0xBAD)} holds role 4")

    def test_a_grant_from_a_leaked_key_is_refused_even_when_revoked_again(self):
        leaked = "0x" + "be" * 32
        self.cast.events += [grant(ROLE_IDS["ADMIN_ROLE"], addr(0xBAD), leaked),
                             revoke(ROLE_IDS["ADMIN_ROLE"], addr(0xBAD), leaked)]
        self.assertRefused(self.run_verify()[0], f"governance changed in {leaked}")

    def test_a_change_a_configured_safe_executed_passes(self):
        executed = "0x" + "5a" * 32
        self.cast.events.append(revoke(ROLE_IDS["GUARDIAN_ROLE"], HOLDERS["guardian"], executed))
        self.cast.receipt_events[executed] = [{"address": HOLDERS["owner"], "topics": [vd.EXECUTION_SUCCESS]}]
        self.assertEqual(self.run_verify()[0], [])

    def test_an_execution_by_a_safe_the_config_does_not_name_is_refused(self):
        executed = "0x" + "5a" * 32
        self.cast.events.append(revoke(ROLE_IDS["GUARDIAN_ROLE"], HOLDERS["guardian"], executed))
        self.cast.receipt_events[executed] = [{"address": addr(0xBAD), "topics": [vd.EXECUTION_SUCCESS]}]
        self.assertRefused(self.run_verify()[0], f"governance changed in {executed}")

    def test_rpcs_that_disagree_are_refused(self):
        lying = FakeCast()
        lying.codes[NAMES["MetaVifi"]] = onchain_code("MetaVifi", NAMES["MetaVifi"]) + "00"
        self.cast = vd.CrossCheckedCast([self.cast, lying])
        self.assertRefused(self.run_verify()[0], "the RPCs disagree on code")

    def test_rpcs_that_agree_pass_and_read_one_block(self):
        honest = FakeCast()
        self.cast = vd.CrossCheckedCast([FakeCast(), honest])
        for fake in self.cast._casts:
            fake.receipts = {tx["hash"]: {"contractAddress": tx["contractAddress"], "status": "true", "blockNumber": "7"}
                             for tx in self.record["transactions"]}
        self.assertEqual(self.run_verify()[0], [])
        self.assertEqual(honest.block, 100)

    def test_base_mainnet_needs_two_different_rpcs(self):
        with self.assertRaisesRegex(ValueError, "two different RPCs"):
            vd.chain_reader(vd.MAINNET_CHAIN_ID, "cast", ["https://a.example", "https://a.example"])

    def test_a_missing_holder_is_refused(self):
        self.cast.members.discard((0, HOLDERS["admin"]))
        self.assertRefused(self.run_verify()[0], "does not hold ADMIN_ROLE")

    def test_a_deploy_key_that_kept_a_role_is_refused(self):
        self.cast.members.add((2, DEPLOYER))
        self.assertRefused(self.run_verify()[0], "deploy key")

    def test_old_genesis_record_is_refused(self):
        for tx in self.record["transactions"]:
            if tx.get("contractName") == "VifiUSDC":
                tx["contractName"] = "MetaVifiFloatStrategy"
        with self.assertRaisesRegex(ValueError, "lacks VifiUSDC"):
            self.run_verify()

    def test_one_contract_at_two_addresses_is_refused(self):
        self.record["transactions"].append(copy.deepcopy(self.record["transactions"][1]))
        self.record["transactions"][-1]["contractAddress"] = addr(0xBAD)
        self.record["receipts"].append({"status": "0x1"})
        with self.assertRaisesRegex(ValueError, "more than once"):
            self.run_verify()

    def test_a_vpamm_hook_its_beacon_does_not_list_is_refused(self):
        self.cast.door_listed = False
        self.assertRefused(self.run_verify()[0], "does not list")

    def test_a_vpamm_beacon_that_runs_another_logic_is_refused(self):
        self.cast.beacon_logic[VPAMM_BEACON] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], f"vpAMMHook {addr(0xBAD)} has no code")

    def test_a_vpamm_beacon_that_obeys_another_core_is_refused(self):
        code = bytearray.fromhex(self.cast.codes[VPAMM_BEACON][2:])
        code[17:49] = int(addr(0xBAD), 16).to_bytes(32, "big")
        self.cast.codes[VPAMM_BEACON] = "0x" + code.hex()
        self.assertRefused(self.run_verify()[0], f"holds {addr(0xBAD)} as an immutable")

    def test_a_vpamm_beacon_that_is_not_this_build_is_refused(self):
        self.cast.codes[VPAMM_BEACON] = onchain_code("vpAMMHook", VPAMM_BEACON)
        self.assertRefused(self.run_verify()[0], f"HookBeacon {VPAMM_BEACON}")

    def test_record_for_another_chain_is_refused(self):
        self.record["transactions"][0]["transaction"]["chainId"] = "0x2105"
        with self.assertRaisesRegex(ValueError, "another chain"):
            self.run_verify()

    def test_wrong_rpc_chain_is_refused(self):
        self.cast.chain = 8453
        with self.assertRaisesRegex(ValueError, "RPC chain"):
            self.run_verify()

    def test_unfinished_broadcast_is_refused(self):
        self.record["pending"] = ["0xabc"]
        with self.assertRaisesRegex(ValueError, "did not finish"):
            self.run_verify()
        self.record["pending"] = []
        self.record["receipts"].pop()
        with self.assertRaisesRegex(ValueError, "without receipts"):
            self.run_verify()

    def test_failed_transaction_is_refused(self):
        self.record["receipts"][0]["status"] = "0x0"
        with self.assertRaisesRegex(ValueError, "failed transaction"):
            self.run_verify()

    def test_record_from_a_commit_this_checkout_lacks_is_refused(self):
        self.record["commit"] = "deadbee"
        with self.assertRaisesRegex(ValueError, "no commit"):
            self.run_verify()

    def test_a_later_release_still_verifies_against_the_live_genesis(self):
        (self.root / "src" / "A.sol").write_text("contract A { function f() external {} }", encoding="utf-8")
        git(self.root, "commit", "-q", "-am", "a later release changes source the genesis does not use")
        self.assertEqual(self.run_verify()[0], [])

    def test_a_later_release_that_changes_deployed_code_is_refused_by_the_code_check(self):
        path = self.root / "out" / "MetaVifi.sol" / "MetaVifi.json"
        changed = artifact("MetaVifi")
        changed["deployedBytecode"]["object"] = changed["deployedBytecode"]["object"][:-2] + "cc"
        path.write_text(json.dumps(changed), encoding="utf-8")
        self.assertRefused(self.run_verify()[0], "MetaVifi")

    def test_a_record_address_the_chain_did_not_create_is_refused(self):
        self.cast.receipts[tx_hash("VifiKeeper")]["contractAddress"] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], "created")

    def test_a_record_transaction_that_failed_on_chain_is_refused(self):
        self.cast.receipts[tx_hash("MetaVifi")]["status"] = "false"
        self.assertRefused(self.run_verify()[0], "did not succeed")

    def test_a_record_transaction_the_chain_does_not_know_is_refused(self):
        del self.cast.receipts[tx_hash("ViFiFactory")]
        self.assertRefused(self.run_verify()[0], "receipts: chain read failed")

    def test_one_failed_chain_read_does_not_hide_the_other_findings(self):
        self.cast.receipts[tx_hash("VifiKeeper")]["contractAddress"] = addr(0xBAD)
        del self.cast.codes[NAMES["OracleGate"]]
        errors, _ = self.run_verify()
        self.assertRefused(errors, "created")
        self.assertRefused(errors, "has no code")

    def test_the_gate_door_policy_does_not_come_from_the_record(self):
        for tx in self.record["transactions"]:
            tx.pop("function", None)
        self.cast.selector_role = 0
        self.assertRefused(self.run_verify()[0], "OracleGate.registerCurrency maps to role")

    def test_committing_the_record_itself_does_not_count_as_a_source_change(self):
        self.write_record()
        git(self.root, "add", "broadcast")
        git(self.root, "commit", "-q", "-m", "record")
        self.assertEqual(vd.verify(self.root, CHAIN, self.cast)[0], [])

    def adapter_at(self, adapter):
        """Both adapter builds are in out/, and the adapter's pointers answer as an honest one's do."""
        for name in vd.ADAPTER_BUILDS:
            path = self.root / "out" / f"{name}.sol" / f"{name}.json"
            path.parent.mkdir(parents=True)
            path.write_text(json.dumps(artifact(name)), encoding="utf-8")
        self.cast.pointers[("adapter", "metaVifi()(address)")] = CORE
        self.cast.pointers[("adapter", "usdc()(address)")] = USDC
        self.cast.pointers[("adapter", "psm()(address)")] = PSM3
        self.cast.pointers[("adapter", "susds()(address)")] = SUSDS
        original_call = self.cast.call
        self.cast.call = lambda to, sig, *a: [self.cast.pointers[("adapter", sig)]] if to.lower() == adapter else original_call(to, sig, *a)

    def test_an_adapter_is_proved_by_its_code(self):
        adapter = addr(0xADA)
        name = "ERC4626Adapter"
        self.adapter_at(adapter)
        self.cast.codes[adapter] = onchain_code(name, adapter)
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])
        tampered = bytearray.fromhex(self.cast.codes[adapter][2:])
        tampered[-1] ^= 1
        self.cast.codes[adapter] = "0x" + tampered.hex()
        self.assertRefused(self.run_verify(adapter=adapter)[0], "ERC4626Adapter")
        self.cast.codes[adapter] = onchain_code(name, adapter)
        self.cast.pointers[("adapter", "usdc()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify(adapter=adapter)[0], "adapter.usdc()")

    def test_the_susds_adapter_is_proved_by_its_code_too(self):
        adapter = addr(0xADB)
        name = "SusdsAdapter"
        self.adapter_at(adapter)
        self.cast.codes[adapter] = onchain_code(name, adapter)
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])
        tampered = bytearray.fromhex(self.cast.codes[adapter][2:])
        tampered[-1] ^= 1
        self.cast.codes[adapter] = "0x" + tampered.hex()
        errors = self.run_verify(adapter=adapter)[0]
        self.assertRefused(errors, "SusdsAdapter")
        self.assertRefused(errors, "ERC4626Adapter")
        self.cast.codes[adapter] = onchain_code(name, adapter)
        self.cast.pointers[("adapter", "metaVifi()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify(adapter=adapter)[0], "adapter.metaVifi()")

    def susds_adapter(self, address_):
        self.adapter_at(address_)
        self.cast.codes[address_] = onchain_code("SusdsAdapter", address_)

    def test_the_susds_adapter_must_hold_the_pinned_psm3(self):
        adapter = addr(0xADC)
        self.susds_adapter(adapter)
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])
        self.cast.pointers[("adapter", "psm()(address)")] = addr(0xBAD)
        errors = self.run_verify(adapter=adapter)[0]
        self.assertRefused(errors, f"adapter.psm() is {addr(0xBAD)}, the pinned PSM3 in script/helpers/Addresses.sol is {PSM3}")
        self.assertEqual(len(errors), 1)

    def test_the_susds_adapter_must_hold_the_pinned_susds(self):
        adapter = addr(0xADD)
        self.susds_adapter(adapter)
        self.cast.pointers[("adapter", "susds()(address)")] = addr(0xBAD)
        errors = self.run_verify(adapter=adapter)[0]
        self.assertRefused(errors, f"adapter.susds() is {addr(0xBAD)}, the pinned SUSDS in script/helpers/Addresses.sol is {SUSDS}")
        self.assertEqual(len(errors), 1)

    def test_the_susds_adapter_over_the_two_pins_swapped_is_refused(self):
        adapter = addr(0xADE)
        self.susds_adapter(adapter)
        self.cast.pointers[("adapter", "psm()(address)")] = SUSDS
        self.cast.pointers[("adapter", "susds()(address)")] = PSM3
        errors = self.run_verify(adapter=adapter)[0]
        self.assertRefused(errors, "adapter.psm()")
        self.assertRefused(errors, "adapter.susds()")

    def test_the_erc4626_adapter_is_not_asked_for_a_psm3(self):
        adapter = addr(0xADF)
        self.adapter_at(adapter)
        self.cast.codes[adapter] = onchain_code("ERC4626Adapter", adapter)
        del self.cast.pointers[("adapter", "psm()(address)")]
        del self.cast.pointers[("adapter", "susds()(address)")]
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])

    def test_a_checkout_that_pins_no_psm3_is_an_error_not_a_pass(self):
        adapter = addr(0xAE0)
        self.susds_adapter(adapter)
        (self.root / "script" / "helpers" / "Addresses.sol").write_text("library Addresses {}\n", encoding="utf-8")
        self.assertRefused(self.run_verify(adapter=adapter)[0], "must pin exactly one address constant PSM3")

    def write_addresses(self, text):
        (self.root / "script" / "helpers" / "Addresses.sol").write_text(text, encoding="utf-8")

    def test_a_checkout_that_pins_the_psm3_twice_is_an_error_not_a_pass(self):
        adapter = addr(0xAE1)
        self.susds_adapter(adapter)
        self.write_addresses(ADDRESSES_SOL + f"address internal constant PSM3 = {addr(0xBAD)};\n")
        self.assertRefused(self.run_verify(adapter=adapter)[0], "must pin exactly one address constant PSM3")

    def test_a_commented_out_constant_is_not_a_pin(self):
        adapter = addr(0xAE2)
        self.susds_adapter(adapter)
        decoys = (f"// address internal constant PSM3 = {addr(0xDEAD)};\n"
                  f"/* address internal constant SUSDS = {addr(0xDEAD)};\n   more */\n")
        self.write_addresses(decoys + ADDRESSES_SOL)
        self.assertEqual(self.run_verify(adapter=adapter)[0], [])

    def test_a_commented_out_constant_does_not_stand_in_for_a_renamed_one(self):
        adapter = addr(0xAE3)
        self.susds_adapter(adapter)
        self.cast.pointers[("adapter", "psm()(address)")] = addr(0xDEAD)
        self.write_addresses(f"// address internal constant PSM3 = {addr(0xDEAD)};\n"
                             + ADDRESSES_SOL.replace("PSM3", "PSM3_REAL"))
        self.assertRefused(self.run_verify(adapter=adapter)[0], "must pin exactly one address constant PSM3")

    # Pinned third-party addresses ---------------------------------------------------------------------------

    def pin_error(self, label, actual, constant, pinned):
        return f"{label} is {actual}, the pinned {constant} in script/helpers/Addresses.sol is {pinned}"

    def test_a_base_deployment_over_the_pinned_addresses_passes(self):
        self.use_mainnet()
        self.assertEqual(self.run_verify()[0], [])

    def test_a_look_alike_usdc_that_the_record_also_names_is_refused_on_base(self):
        self.use_mainnet()
        self.cast.set_pins(usdc=addr(0xBAD), pm=MAINNET_PM)
        for tx in self.record["transactions"]:
            if tx.get("contractName") == "VifiUSDC":
                tx["arguments"][1] = addr(0xBAD)
        errors, _ = self.run_verify()
        self.assertEqual(errors, [self.pin_error("core.usdc()", addr(0xBAD), "USDC", MAINNET_USDC)])

    def test_on_sepolia_the_record_is_the_only_reference_for_usdc_and_the_output_says_so(self):
        self.assertEqual(self.run_verify()[0], [])
        self.assertNoted(f"core.usdc() is {USDC}: chain {CHAIN} pins no usdc, so only the record vouches for it")
        self.cast.pointers[("core", "usdc()(address)")] = addr(0xBAD)
        self.assertRefused(self.run_verify()[0], "core.usdc() is")

    def test_a_pool_manager_that_is_not_the_pinned_one_is_refused(self):
        self.cast.set_pins(pm=addr(0xBAD))
        errors, _ = self.run_verify()
        self.assertEqual(errors, [self.pin_error("core.poolManager()", addr(0xBAD), "POOL_MANAGER_BASE_SEPOLIA", PM)])

    def test_the_pin_is_the_chains_own(self):
        self.use_mainnet()
        self.cast.set_pins(usdc=MAINNET_USDC, pm=PM)
        errors, _ = self.run_verify()
        self.assertEqual(errors, [self.pin_error("core.poolManager()", PM, "POOL_MANAGER", MAINNET_PM)])

    def test_a_permit2_that_is_not_the_pinned_one_is_refused(self):
        self.cast.set_pins(permit2=addr(0xBAD))
        errors, _ = self.run_verify()
        self.assertEqual(errors, [self.pin_error("keeper.permit2()", addr(0xBAD), "PERMIT2", PERMIT2)])

    def test_a_chain_with_no_pins_is_compared_with_the_record_and_says_so(self):
        notes, errors = [], []
        self.assertIsNone(vd.pinned_dependencies(self.root, 31_337))
        vd.check_pins(self.cast, self.root, 31_337, vd.deployed(self.record), errors, notes)
        self.assertEqual(errors, [])
        self.assertIn("no pinned third-party addresses", notes[0])

    def test_a_checkout_that_lacks_a_pinned_constant_is_an_error_not_a_pass(self):
        self.write_addresses(ADDRESSES_SOL.replace("POOL_MANAGER_BASE_SEPOLIA", "POOL_MANAGER_RENAMED"))
        self.assertRefused(self.run_verify()[0],
                           "pinned addresses: script/helpers/Addresses.sol must pin exactly one address constant "
                           "POOL_MANAGER_BASE_SEPOLIA")

    def test_each_pointer_the_wiring_reads_must_agree_with_the_record(self):
        pointers = dict(self.cast.pointers)
        for key, label in ((("factory", "meta()(address)"), "factory.meta()"),
                           (("factory", "oracleGate()(address)"), "factory.oracleGate()"),
                           (("zk", "gate()(address)"), "zk.gate()"),
                           (("hook", "metaVifi()(address)"), "vpAMMHook.metaVifi()"),
                           (("keeper", "usdc()(address)"), "keeper.usdc()")):
            with self.subTest(label):
                self.cast.pointers = {**pointers, key: addr(0xBAD)}
                self.assertRefused(self.run_verify()[0], f"{label} is {addr(0xBAD)}")

    def test_the_keeper_and_the_hook_must_use_the_cores_pool_manager(self):
        for key, label in ((("keeper", "poolManager()(address)"), "keeper.poolManager()"),
                           (("hook", "poolManager()(address)"), "vpAMMHook.poolManager()")):
            with self.subTest(label):
                self.cast.pointers[key] = addr(0xBAD)
                self.assertRefused(self.run_verify()[0], f"{label} is {addr(0xBAD)}, the core's is {PM}")
                self.cast.pointers[key] = PM

    # Immutables with no getter --------------------------------------------------------------------------------

    def set_word(self, name, slot, value):
        where = NAMES[name]
        code = bytearray.fromhex(self.cast.codes[where][2:])
        code[17 + 32 * slot:49 + 32 * slot] = int(value, 16).to_bytes(32, "big")
        self.cast.codes[where] = "0x" + code.hex()

    def assertForeign(self, name, slot, missing):
        self.set_word(name, slot, addr(0xBAD))
        errors, _ = self.run_verify()
        self.assertEqual(errors, [f"{name} {NAMES[name]} holds {addr(0xBAD)} as an immutable, which the wiring does not give it",
                                  f"{name} {NAMES[name]} does not hold {missing} as an immutable"])

    def test_a_gate_that_obeys_another_governance_is_refused(self):
        self.assertForeign("OracleGate", 0, NAMES["VifiGovernance"])

    def test_a_keeper_that_obeys_another_governance_is_refused(self):
        self.assertForeign("VifiKeeper", 5, NAMES["VifiGovernance"])

    def test_a_vault_that_obeys_another_governance_is_refused(self):
        self.assertForeign("VifiUSDC", 3, NAMES["VifiGovernance"])

    def test_an_oracle_that_accepts_publishes_from_another_gate_is_refused(self):
        self.cast.pointers[("zk", "gate()(address)")] = addr(0xBAD)
        self.assertEqual(self.run_verify()[0], [f"zk.gate() is {addr(0xBAD)}, the record says {GATE}"])

    def test_an_oracle_logic_built_over_another_core_is_refused(self):
        self.assertForeign("OracleZk", 0, CORE)

    def test_each_proxy_is_named_by_the_logic_it_was_created_over(self):
        names = self.run_verify()[1]
        for where, name in PROXIES.items():
            self.assertEqual((names[name], names[f"{name}Implementation"]), (where, NAMES[name]))
        self.assertNotIn("ERC1967Proxy", names)

    def test_the_order_of_the_proxies_in_the_record_does_not_name_them(self):
        txs = self.record["transactions"]
        core_proxy = next(tx for tx in txs if tx["contractAddress"] == CORE)
        txs.remove(core_proxy)
        txs.append(core_proxy)
        self.assertEqual(self.run_verify()[0], [])

    def test_two_proxies_over_one_logic_contract_are_refused(self):
        twin = copy.deepcopy(next(tx for tx in self.record["transactions"] if tx["contractAddress"] == GATE))
        twin["contractAddress"] = addr(0xBAD)
        self.record["transactions"].append(twin)
        self.record["receipts"].append({"status": "0x1"})
        with self.assertRaisesRegex(ValueError, "two proxies over the logic"):
            self.run_verify()

    def test_a_record_with_no_proxy_over_a_logic_contract_is_refused(self):
        for name in ("MetaVifi", "OracleGate", "VifiUSDC"):
            with self.subTest(name):
                record = copy.deepcopy(self.record)
                proxy = next(tx for tx in self.record["transactions"] if tx.get("arguments", [None])[0] == NAMES[name])
                proxy["arguments"][0] = addr(0xBAD)
                with self.assertRaisesRegex(ValueError, f"no proxy over {name}"):
                    self.run_verify()
                self.record = record

    def test_a_gate_proxy_that_creates_no_oracle_proxy_is_refused(self):
        next(tx for tx in self.record["transactions"] if tx["contractAddress"] == GATE).pop("additionalContracts")
        with self.assertRaisesRegex(ValueError, "must create one contract, the OracleZk proxy"):
            self.run_verify()

    def test_an_oracle_proxy_over_another_logic_contract_is_refused(self):
        for where, label in ((GATE, "OracleGate"), (ZK, "OracleZk"), (VAULT, "VifiUSDC")):
            with self.subTest(label):
                logic = self.cast.oracle_logic[where]
                self.cast.oracle_logic[where] = addr(0xBAD)
                self.assertRefused(self.run_verify()[0], f"{label} {addr(0xBAD)} has no code")
                self.assertNoted(f"{label} runs {addr(0xBAD)}, which genesis did not create")
                self.cast.oracle_logic[where] = logic

    def test_an_oracle_proxy_that_was_never_initialized_is_refused(self):
        for where, label in ((GATE, "OracleGate"), (ZK, "OracleZk"), (VAULT, "VifiUSDC")):
            with self.subTest(label):
                self.cast.oracle_initialized[where] = 0
                self.assertEqual(self.run_verify()[0],
                                 [f"the {label} proxy's initialized version is 0, expected 1"])
                self.cast.oracle_initialized[where] = 1

    def test_an_oracle_proxy_with_other_code_is_refused(self):
        for where, label in ((GATE, "OracleGate"), (ZK, "OracleZk"), (VAULT, "VifiUSDC")):
            with self.subTest(label):
                code = self.cast.codes[where]
                self.cast.codes[where] = code + "00"
                self.assertRefused(self.run_verify()[0], f"ERC1967Proxy {where}: code is")
                self.cast.codes[where] = code

    def test_a_keeper_immutable_that_disagrees_with_its_getter_is_refused(self):
        self.assertForeign("VifiKeeper", 3, PERMIT2)

    def test_a_governance_slot_that_holds_another_known_address_is_still_refused(self):
        self.set_word("VifiKeeper", 5, PM)
        errors, _ = self.run_verify()
        self.assertEqual(errors, [f"VifiKeeper {NAMES['VifiKeeper']} does not hold {NAMES['VifiGovernance']} as an immutable"])

    def test_numbers_and_hashes_among_the_immutables_are_not_addresses(self):
        artifact_ = {"deployedBytecode": {"immutableReferences": {str(i): [{"start": 32 * i, "length": 32}] for i in range(4)}}}
        words = [5, (1 << 200) | 5, int(addr(0xAB), 16), (1 << 64) - 1]
        code = "0x" + b"".join(word.to_bytes(32, "big") for word in words).hex()
        self.assertEqual(vd.immutable_addresses(code, artifact_, addr(1)), {addr(0xAB)})
        with self.assertRaisesRegex(ValueError, "shorter than its immutable slots"):
            vd.immutable_addresses("0x00", artifact_, addr(1))

    # The core's numeric limits --------------------------------------------------------------------------------

    def limit_slot(self, name):
        return 5 + list(LIMITS).index(name)

    def set_limit(self, name, value):
        self.set_word("MetaVifi", self.limit_slot(name), hex(value))

    def test_each_numeric_limit_of_the_logic_contract_must_be_the_configured_one(self):
        honest = self.cast.codes[LOGIC]
        for name, value in LIMITS.items():
            with self.subTest(name):
                self.cast.codes[LOGIC] = honest
                self.set_limit(name, value + 1)
                errors, _ = self.run_verify()
                self.assertEqual(len(errors), 1, errors)
                self.assertRefused(errors, f"the core's {name} is {value + 1}, config.toml gives")

    def test_a_limit_the_core_does_not_read_after_construction_is_noted(self):
        self.assertEqual(self.run_verify()[0], [])
        for name in CONSTRUCTOR_ONLY:
            self.assertNoted(f"holds no copy of {name}")

    def test_a_build_without_an_ast_is_an_error_not_a_pass(self):
        built = artifact("MetaVifi")
        del built["ast"]
        (self.root / "out" / "MetaVifi.sol" / "MetaVifi.json").write_text(json.dumps(built), encoding="utf-8")
        self.assertRefused(self.run_verify()[0], "no AST")

    def test_a_new_numeric_immutable_with_no_config_key_is_refused(self):
        built = artifact("MetaVifi")
        nodes = built["ast"]["nodes"][0]["nodes"]
        nodes.append({"nodeType": "VariableDeclaration", "mutability": "immutable", "id": 99, "name": "i_newLimit",
                      "typeDescriptions": {"typeString": "uint256"}})
        (self.root / "out" / "MetaVifi.sol" / "MetaVifi.json").write_text(json.dumps(built), encoding="utf-8")
        self.assertRefused(self.run_verify()[0], "i_newLimit has no config.toml key")

    def test_an_immutable_the_core_source_does_not_declare_must_hold_the_logic_address(self):
        self.set_word("MetaVifi", 4, hex(7))
        self.assertRefused(self.run_verify()[0], "holds an immutable that MetaVifi.sol does not declare")

    def test_a_config_without_a_limit_key_is_an_error_not_a_pass(self):
        (self.root / "config.toml").write_text(CONFIG.replace("rr_max", "rr_maximum"), encoding="utf-8")
        self.assertRefused(self.run_verify()[0], "limits: config.toml has no [core] rr_max")

    # Reclaim verifier -------------------------------------------------------------------------------------------

    def bind(self, verifier=RECLAIM, currency=CURRENCY):
        self.cast.zk_events.append({"address": ZK, "topics": [
            vd.PROOF_REQUEST_BOUND, currency, "0x" + verifier[2:].rjust(64, "0")], "data": "0x",
            "transactionHash": tx_hash("OracleGate")})
        self.cast.verifiers[currency] = verifier

    def test_a_genesis_with_no_proof_request_passes_and_says_none_is_bound(self):
        self.assertEqual(self.run_verify()[0], [])
        self.assertNoted("0 proof request(s) bound")

    def test_a_proof_request_on_the_pinned_verifier_passes(self):
        self.bind()
        self.assertEqual(self.run_verify()[0], [])
        self.assertNoted("1 proof request(s) bound, each on the pinned RECLAIM_VERIFIER_BASE_SEPOLIA")

    def test_a_proof_request_on_another_verifier_is_refused(self):
        self.bind(verifier=addr(0xBAD))
        errors, _ = self.run_verify()
        self.assertEqual(errors, [self.pin_error(f"OracleZk proof request of {CURRENCY}", addr(0xBAD),
                                                 "RECLAIM_VERIFIER_BASE_SEPOLIA", RECLAIM)])

    def test_the_live_request_decides_not_an_earlier_bind(self):
        self.bind(verifier=addr(0xBAD))
        self.bind(verifier=RECLAIM)
        self.assertEqual(self.run_verify()[0], [])
        self.bind(verifier=addr(0xBAD))
        self.assertEqual(len(self.run_verify()[0]), 1)

    def test_other_oracle_events_are_not_proof_requests(self):
        self.cast.zk_events.append({"address": ZK, "topics": ["0x" + "11" * 32, CURRENCY], "data": "0x",
                                    "transactionHash": tx_hash("OracleGate")})
        self.assertEqual(self.run_verify()[0], [])
        self.assertNoted("0 proof request(s) bound")

    def test_base_takes_its_own_verifier_not_sepolias(self):
        self.use_mainnet()
        self.bind(verifier=MAINNET_RECLAIM)
        self.assertEqual(self.run_verify()[0], [])
        self.bind(verifier=RECLAIM, currency="0x" + "c2" * 32)
        errors, _ = self.run_verify()
        self.assertEqual(errors, [self.pin_error("OracleZk proof request of 0x" + "c2" * 32, RECLAIM,
                                                 "RECLAIM_VERIFIER", MAINNET_RECLAIM)])

    def test_the_input_checks_do_not_replay_the_oracle_events_either(self):
        self.bind(verifier=addr(0xBAD))
        self.cast.logs = None  # a call would raise
        self.assertEqual(self.run_verify(replay_events=False)[0], [])

    # Live delays --------------------------------------------------------------------------------------------------

    def test_the_live_delays_are_printed_and_never_compared(self):
        self.cast.curator_delay, self.cast.grant_delay = 86_400, 432_000
        self.assertEqual(self.run_verify()[0], [])
        self.assertNoted("Curator execution delay 86400 s;")
        self.assertNoted("role grant delay: admin 432000 s, owner 432000 s, curator 432000 s, "
                         "allocator 432000 s, guardian 432000 s")

    def test_the_per_recipe_checks_do_not_print_the_delays(self):
        self.assertEqual(self.run_verify(replay_events=False)[0], [])
        self.assertFalse(any("delay" in note for note in self.notes), self.notes)

    def test_a_scheduled_curator_delay_change_is_printed_and_a_finished_one_is_not(self):
        self.cast.curator_delay, self.cast.pending_delay = 86_400, 0
        self.cast.pending_effect = self.cast.now + 5
        self.run_verify()
        self.assertNoted("Curator execution delay 86400 s, changing to 0 s at unix time 1005;")
        self.cast.pending_effect = self.cast.now
        self.run_verify()
        self.assertNoted("Curator execution delay 86400 s;")
        self.assertFalse(any("changing" in note for note in self.notes), self.notes)

    def test_a_failed_delay_read_is_an_error(self):
        original = self.cast.call
        def call(to, signature, *args):
            if signature.startswith("getRoleGrantDelay"):
                raise ValueError("chain read failed: cast call")
            return original(to, signature, *args)
        self.cast.call = call
        self.assertRefused(self.run_verify()[0], "delays: chain read failed")


class PinTableTest(unittest.TestCase):
    """The tool's table of pinned constants must say what the deploy helper binds, or a pin could drift silently."""

    @staticmethod
    def source(path):
        return (ROOT / path).read_text(encoding="utf-8")

    def chain_ids(self):
        ids = {name: int(value) for name, value in re.findall(r"uint256 internal constant (\w+) = (\d+);",
                                                              self.source("script/helpers/Addresses.sol"))}
        self.assertEqual((ids["BASE"], ids["BASE_SEPOLIA"]), (8453, 84532))
        return ids

    def test_usdc_and_pool_manager_follow_deploy_network_config(self):
        deploy = self.source("script/helpers/Deploy.sol")
        start = deploy.index("function networkConfig(")
        body = deploy[start:deploy.index("\n    }\n", start)]
        ids = self.chain_ids()
        branches = re.split(r"chainId == Addresses\.", body)[1:]
        self.assertEqual({ids[re.match(r"\w+", branch).group()] for branch in branches}, set(vd.PINNED_DEPENDENCIES))
        for branch in branches:
            chain = ids[re.match(r"\w+", branch).group()]
            for key, field in (("usdc", "usdc"), ("pool_manager", "poolManager")):
                found = re.search(rf"(?:{field}:\s*|network\.{field}\s*=\s*)Addresses\.(\w+)", branch)
                self.assertEqual(found.group(1) if found else None, vd.PINNED_DEPENDENCIES[chain][key], (chain, key))

    def test_the_reclaim_verifier_follows_the_chain_view(self):
        addresses = self.source("script/helpers/Addresses.sol")
        found = re.search(r"isMainnet\(\)\s*\?\s*(\w+)\s*:\s*(\w+)", addresses[addresses.index("function reclaimVerifier()"):])
        ids = self.chain_ids()
        self.assertEqual(found.groups(), (vd.PINNED_DEPENDENCIES[ids["BASE"]]["reclaim_verifier"],
                                          vd.PINNED_DEPENDENCIES[ids["BASE_SEPOLIA"]]["reclaim_verifier"]))

    def test_the_keeper_takes_the_one_permit2_constant_on_every_chain(self):
        self.assertIn("ISignatureTransfer(Addresses.PERMIT2)", self.source("script/helpers/Deploy.sol"))
        self.assertEqual({row["permit2"] for row in vd.PINNED_DEPENDENCIES.values()}, {"PERMIT2"})

    def test_every_constant_in_the_table_is_pinned_once_in_the_real_file(self):
        for chain in vd.PINNED_DEPENDENCIES:
            for key, (constant, pinned) in vd.pinned_dependencies(ROOT, chain).items():
                with self.subTest(chain=chain, key=key):
                    self.assertEqual(constant is None, pinned is None)
                    if constant:
                        self.assertEqual(vd.address(pinned), pinned.lower())

    def test_the_proof_request_topic_is_the_events_signature(self):
        # The event's types as the interface declares them, with the enum as the uint8 it is on the wire.
        event = re.search(r"event ProofRequestBound\((.*?)\);", self.source("src/interfaces/IOracleZk.sol"), re.S).group(1)
        kinds = [part.split()[0] for part in re.sub(r"\s+", " ", event).split(",")]
        self.assertEqual(kinds, ["bytes32", "address", "string", "bytes32", "DataTypes.SourceDateFormat", "uint64"])
        cast = shutil.which("cast")
        if not cast:
            self.skipTest("cast is not on PATH")
        # Python has no keccak, so the topic is checked against cast.
        signature = "ProofRequestBound(bytes32,address,string,bytes32,uint8,uint64)"
        result = subprocess.run([cast, "sig-event", signature], capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.strip(), vd.PROOF_REQUEST_BOUND)


class RoleTableTest(unittest.TestCase):
    def test_the_table_of_the_real_source_is_read_whole(self):
        rows = vd.role_table(ROOT)
        counts = {binder: sum(1 for row in rows if row[0] == binder) for binder in vd.BINDERS}
        self.assertEqual(counts, {"bindMetaVifi": 19, "bindKeeper": 4, "bindVault": 2})
        self.assertIn(("bindMetaVifi", "listAdapter", "CURATOR_ROLE"), rows)
        self.assertIn(("bindMetaVifi", "deployIdle", "ALLOCATOR_ROLE"), rows)
        self.assertEqual(len(rows), len({(binder, function) for binder, function, _ in rows}))
        self.assertLessEqual({role for _, _, role in rows}, set(ROLE_IDS))

    def read(self, old, new):
        with tempfile.TemporaryDirectory() as tmp:
            write_governance_source(Path(tmp))
            path = Path(tmp) / vd.GOVERNANCE_SOURCE
            source = path.read_text(encoding="utf-8")
            self.assertIn(old, source)
            path.write_text(source.replace(old, new, 1), encoding="utf-8")
            return vd.role_table(Path(tmp))

    def test_a_source_the_tool_cannot_read_whole_is_refused(self):
        cases = {
            "cannot read every entry": ("curatorSelectors[0] = MetaVifi.listAdapter.selector;",
                                        "curatorSelectors[0] = bytes4(0x01020304);"),
            "does not bind each selector array once": ("_bind(target, curatorSelectors, CURATOR_ROLE);", ""),
            "binds selectors outside": ("    function _bind(", "    function bindMore(address target) external {\n"
                                        "        _bind(target, more, OWNER_ROLE);\n    }\n    function _bind("),
            "has no bindVault": ("function bindVault", "function bindOther"),
        }
        for message, (old, new) in cases.items():
            with self.subTest(message), self.assertRaisesRegex(ValueError, message):
                self.read(old, new)


class CoreLimitTableTest(unittest.TestCase):
    """The table of limits must cover the real core and name the keys the deploy helper reads."""

    def test_the_table_names_every_numeric_immutable_of_the_core(self):
        core = (ROOT / "src" / "MetaVifi.sol").read_text(encoding="utf-8")
        declared = set(re.findall(r"^\s*uint256 (?:public |internal )?immutable (\w+);", core, re.M))
        self.assertEqual(declared, set(vd.CORE_LIMITS))

    def test_each_key_is_the_one_the_deploy_helper_reads_and_config_toml_holds(self):
        deploy = (ROOT / "script" / "helpers" / "Deploy.sol").read_text(encoding="utf-8")
        config = (ROOT / "config.toml").read_text(encoding="utf-8")
        for name, (table, key) in vd.CORE_LIMITS.items():
            with self.subTest(name):
                self.assertIn(f'".{table}.{key}"', deploy)
                self.assertGreater(vd.config_number(config, table, key), 0)


class CastReadTest(unittest.TestCase):
    def test_block_time_asks_for_the_pinned_block_and_the_latest_otherwise(self):
        calls = []

        def run(args, **_):
            calls.append(args)
            return subprocess.CompletedProcess(args, 0, stdout="1700000000\n")

        with mock.patch.object(vd.subprocess, "run", run):
            cast = vd.Cast("cast", "https://rpc.example/key")
            self.assertEqual(cast.block_time(), 1_700_000_000)
            cast.block = 123
            cast.block_time()
        self.assertEqual(calls[0], ["cast", "block", "latest", "--field", "timestamp", "--rpc-url", "https://rpc.example/key"])
        self.assertEqual(calls[1][:5], ["cast", "block", "123", "--field", "timestamp"])


class FundFloatRecipeTest(unittest.TestCase):
    def test_the_record_check_runs_before_the_deposit_is_sent(self):
        result = subprocess.run([
            "make", "-n", "fund-float", "LP_PASSWORD=x", f"LP_SENDER={addr(2)}", f"LP_VAULT={addr(4)}",
            "CHAIN_ID=31337", "RPC_URL_31337=http://127.0.0.1:1",
        ], cwd=ROOT, capture_output=True, text=True)
        lines = result.stdout.splitlines()
        check = next(i for i, line in enumerate(lines) if "verify_deployment.py" in line and "--lp-vault" in line)
        send = next(i for i, line in enumerate(lines) if "FundFloat.s.sol" in line)
        self.assertLess(check, send)


if __name__ == "__main__":
    unittest.main()
