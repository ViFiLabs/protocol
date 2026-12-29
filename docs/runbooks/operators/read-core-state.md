# Read values the core has no getter for

For proposers and for whoever runs monitoring. The core keeps these values in storage and reads them out through `extsload(bytes32)`. No deployment of this core exists yet, so this page is not checked against a live network.

`<Core>` is the address that callers use. It is the proxy, the `ERC1967Proxy` entry in the deployment record. The `MetaVifi` entry there is the logic contract behind the proxy, and it holds none of the protocol's state.

## Read a stored value

1. Work out the slot with the command in the table.
2. Read the word: `cast call <Core> "extsload(bytes32)(bytes32)" <slot> --rpc-url "$RPC_URL_<chainId>"`.
3. Decode the word as the table says. Zero means none.

| Value | Slot command | Decode |
|---|---|---|
| `pendingLossSince`: when the unbooked loss was first found, unix seconds | `cast to-uint256 40` | `cast to-dec <word>` |
| `cosignedAtOf(id)`: when the Guardian last co-signed termination, unix seconds | `cast index bytes32 <id> 11` | `cast to-dec <word>` |
| `thetaBreachedAtOf(id)`: when the open theta breach was first measured, unix seconds | `cast index bytes32 <id> 37` | The last 10 hex characters of the word only: `cast to-dec 0x<last 10>` |
| `silentSince(venue)`: when the venue's current silence was first found, unix seconds | `cast index address <venue> 24` | `cast to-dec <word>` |
| `depthNextAt`: the earliest time the next depth move can run, unix seconds | `cast to-uint256 38` | `cast to-dec <word>` |
| `defendSpentOf(id)`: the Allocator's spend in the current defend window, USDC 6 dp | `cast index bytes32 <id> 12` | `cast to-dec <word>` |
| `defendWindowStartOf(id)`: when the current defend window started, unix seconds | `cast index bytes32 <id> 13` | `cast to-dec <word>` |
| `genesisDOf(id)`: the ssAMM pool's `D` at genesis, WAD | `cast index bytes32 <id> 39` | `cast to-dec <word>` |
| `otc(id)`, first word: the forward price `pFwd` (fiat per USD, WAD) and the floor `floorZF` (WAD) | `cast index bytes32 <id> 14` | `pFwd` is the last 32 hex characters, `floorZF` the 32 before them |
| `otc(id)`, second word: `floorZR` and the reverse price `pRev` | The slot above plus 1: `python3 -c 'print(hex(int("<slot>", 16) + 1))'` | `floorZR` is the last 32 hex characters, `pRev` the 32 before them |

`src/lib/CoreStateLib.sol` holds the same slot numbers, and contracts read through it.

## Read a deploy-time limit

`pauseMax`, `pendingLossWindow`, `defendWindow`, `defendCapBps` and `rrMax` are fixed in the logic contract's code. There is no on-chain read for them. Read them from `config.toml` at the tag of the release that is live:

| Limit | `config.toml` key |
|---|---|
| `pauseMax` | `[governance.windows].pause_max` |
| `pendingLossWindow` | `[governance.windows].pending_loss_window` |
| `defendWindow` | `[governance.windows].defend_window` |
| `defendCapBps` | `[governance.caps].defend_cap_bps` |
| `rrMax` | `[core].rr_max` |

An upgrade can change each of these. After an upgrade, read them from the release that the upgrade deployed.
