# Base Sepolia dependency recon

What it would take to deploy this POC to Base Sepolia (chain `84532`).

The POC's thesis is that it **rents** infrastructure rather than building it. Rented
infrastructure only works where it exists, so the deployment question reduces to: which of
the ten addresses in `src/Addresses.sol` exist on Base Sepolia, and what replaces each that
does not.

**Method.** Every address below was verified on-chain with `cast code` / `cast call` against
`https://sepolia.base.org` at block ~46,620,365 (2026-09-09). No address is reported on the
strength of documentation alone; where a doc named an address, the address was then called
and made to identify itself. Addresses that could not be found are reported as **NOT FOUND**
rather than guessed.

**A note on byte counts.** The counts below are true runtime-bytecode lengths
(`(len(hex) - 2) / 2`). The briefing's figures for PoolManager (48,021) and USDC (3,599) are
hex-character counts including the `0x` prefix and a trailing newline; they describe the same
two contracts at exactly half these values. Reconciled: PoolManager 24,009 bytes, USDC 1,798
bytes.

---

## The table

| # | Dependency | Status | Base Sepolia address | Bytes | How to obtain a balance | Recommended action |
|---|---|---|---|---|---|---|
| 1 | `USDC` | **LIVE** | `0x036CbD53842c5426634e7929541eC2318f3dCF7e` | 1,798 | Circle faucet (`faucet.circle.com`, Base Sepolia). `symbol()="USDC"`, `decimals()=6`, supply 89.3bn | **Use as-is.** Only address change is the constant. |
| 2 | `CNGN` | **EXISTS-BUT-UNUSABLE** | `0xe2387F04d3858e7Cb64Ef5Ed6617f9B2fcEEAfa2` | 2,196 (ERC-1967 proxy; impl `0xd9992dd72133eee9fbaa34070a77eab31d5bebec`, 8,239) | **No self-serve route.** `mint(uint256,address)` reverts `"Minter not authorized to sign"` — *including from the token's own `owner()`* | Ask the cNGN operator to whitelist a deployer, **or** deploy a 6-dp mock. See §2. |
| 3 | `USDS` | **NOT FOUND** | — | — | — | Drop. Sky has no testnet deployment. See §3. |
| 4 | `SUSDS` | **NOT FOUND** | — | — | — | Drop with `SusdsAdapter`. See §3. |
| 5 | `PSM3` | **NOT FOUND** | — | — | — | Drop `SusdsAdapter` entirely. See §3. |
| 6 | `MORPHO_PRIME_USDC` | **NOT FOUND** (vault layer absent; Morpho Blue itself is live) | Blue: `0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb` (15,623). No MetaMorpho factory on 84532 | — | Self-deposit after deploying a vault | Deploy a plain ERC-4626 over Sepolia USDC. `ERC4626Adapter` takes the vault as a **constructor arg**, so no code change. See §4. |
| 7 | `POOL_MANAGER` | **LIVE** | `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408` | 24,009 | n/a | **Use as-is.** |
| 8 | `POSITION_MANAGER` | **LIVE** | `0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80` | 23,877 | n/a | **Use as-is.** Verified two ways: `name()="Uniswap v4 Positions NFT"`, `symbol()="UNI-V4-POSM"`, and `poolManager()` returns row 7 exactly. `permit2()` = `0x000000000022D473030F116dDEE9F6B43aC78BA3` (live, 9,152 bytes). |
| 9 | `YEARN_FACTORY` | **LIVE — same address as mainnet** | `0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F` | 3,816 | n/a | **Use as-is, constant unchanged.** `name()="Yearn v3.0.4 Vault Factory"`, `apiVersion()="3.0.4"`, `shutdown()=false`, `governance()=0x6f3cBE2ab3483EC4BA7B672fbdCa0E9B33F88db8`, `vault_original()=0xd8063123BBA3B480569244AE66BFE72B6c84b00d`. |
| 10 | `NGN_USD_FEED` | **NOT FOUND** | — | — | — | **Mock.** Chainlink runs exactly 9 feeds on Base Sepolia and NGN is not among them. Trivial to mock. See §1. |
| 11 | `CREATE2_PROXY` | **LIVE — byte-identical** | `0x4e59b44847b379578588920cA78FbF26c0B4956C` | 69 | n/a | **Use as-is.** Runtime bytecode matches `test/Addresses.t.sol:79`'s pin exactly. Hook mining is unaffected. |

**Counts: 5 LIVE · 5 NOT FOUND · 1 EXISTS-BUT-UNUSABLE.**

There is also a **twelfth, undeclared dependency** that is not in `Addresses.sol` and will
break a naive deploy — see §5.

---

## §1 — The NGN oracle: absent, and the cheapest thing on this page to replace

Chainlink's Base Sepolia feed directory contains **9 feeds total**, verified by pulling the
reference-data JSON directly rather than reading a rendered page:

```
DAI/USD  BTC/USD  LINK/USD  CBETH/USD  CBETH/ETH  ETH/USD  USDT/USD  LINK/ETH  USDC/USD
```

No NGN pair. The Base **mainnet** directory (186 feeds) does contain `NGN / USD` at exactly
`0xdfbb5Cbc88E382de007bfe6CE99C388176ED80aD` — the address the POC pins — so the POC's
constant is correct and Sepolia simply has no equivalent. That address has **no code** on
Sepolia, which is the dangerous case the recon was meant to catch: copying the constant
across would compile, deploy, and then revert on first read.

For reference, the mainnet feed is healthy: `latestRoundData()` answered `75576` (8 dp,
≈1,323 NGN/USD) updated 43 minutes before probing, comfortably inside
`ChainlinkRateSource`'s 2-day `maxAge`.

**Recommended action: mock it.** This is genuinely cheap because `ChainlinkRateSource` takes
`feed_` as a **constructor argument** and never reads `Addresses.NGN_USD_FEED`. A mock needs
only the two members that contract actually calls:

```sol
function decimals() external view returns (uint8);            // return 8
function latestRoundData() external view returns (
    uint80 roundId, int256 answer, uint256 startedAt,
    uint256 updatedAt, uint80 answeredInRound);                // answer > 0, updatedAt = now
```

`ChainlinkRateSource` reverts `BadRate()` on `answer <= 0` and `StaleRate()` past
`updatedAt + 2 days`, so the mock needs a setter and a keeper (or a `updatedAt` that always
returns `block.timestamp`). Nothing else on the feed interface is touched. Cost: one small
contract, no first-party code change.

## §2 — cNGN: live, and the one thing we cannot solve by writing code

This is the finding that most changes the shape of the answer. The briefing anticipated that
cNGN would be the least likely to exist on any testnet. **It exists.** The cNGN team's own
repository (`wrappedcbdc/stablecoin-cngn`) names a Base Sepolia deployment, and it verifies:

| Call | Answer |
|---|---|
| `name()` / `symbol()` | `"cNGN"` / `"cNGN"` |
| `decimals()` | `6` — matches mainnet |
| `totalSupply()` | 15,808,276,215.5 cNGN |
| `owner()` | `0x14CbDD04a01492cfe0244118672dD25c6B936C24` |
| `paused()` | `false` |
| ERC-1967 impl slot | `0xd9992dd72133eee9fbaa34070a77eab31d5bebec` |

The problem is **acquisition**. Selector extraction from the implementation bytecode found
`0x94bf804d` = `mint(uint256,address)`, and simulating it fails:

```
cast call <cNGN> "mint(uint256,address)" 1000000 <recipient> --from <any address>
  => execution reverted: "Minter not authorized to sign"
```

That revert is returned **even when `--from` is the token's own `owner()`**. Minting is gated
by a separate admin-operations contract — the implementation's outbound selectors include
`canMint(address)`, `mintAmount(address)`, `isInternalUserWhitelisted(address)`,
`isExternalSenderWhitelisted(address)` and `isBlackListed(address)`, none of which the token
implements itself. So a deployer must be added to `canMint` **and** given a `mintAmount`
allowance by the cNGN operator.

`owner()` holds a zero balance, so there is no obvious counterparty to ask for a transfer
either, and **impersonation does not work off-fork** — `deal`/`prank` are fork-only
cheatcodes, and `test/ForkFixture.sol:71` is exactly where the POC currently gets its cNGN
(`deal(Addresses.CNGN, to, amount, true)`). That line has no Sepolia equivalent.

**The good news: substitution is nearly free.** cNGN is used *only as a plain ERC-20*
anywhere in this codebase. `grep` over `src/` finds the constant and nothing else; every
other reference is `IERC20(Addresses.CNGN).balanceOf/approve` in tests, or passing the
address as the `rwaFiat` field. **No cNGN-specific function is called anywhere in the POC.**
A 6-decimal mock ERC-20 with an open `mint` is a complete functional substitute.

Two caveats on the mock:
- Keep `decimals() = 6`. The fiat leg's scaling assumes it.
- v4 sorts a `PoolKey` by address, so the mock's address decides `ftIsCurrency0`. The suite
  already handles both orderings (`test/SsammHook.t.sol:1186` deliberately loops until the
  mirror token lands on a chosen side), so this is a thing to be aware of, not a blocker.

**Recommendation: pursue both.** Deploy the mock so the POC is unblocked today, and in
parallel ask the cNGN operator to whitelist the deployer. Whitelisting turns a mocked leg
into a genuinely rented one with a one-line constant change and no code edit.

## §3 — Sky / Spark: mainnet-only, drop the venue

`USDS`, `SUSDS` and `PSM3` are all **NOT FOUND** on Base Sepolia — none of the three mainnet
addresses has any code there.

This is not an artefact of my search. Spark's own address registry
(`sparkdotfi/spark-address-registry`) contains **no testnet file at all**: its `src/`
directory holds only mainnet chains (`Base.sol`, `Ethereum.sol`, `Arbitrum.sol`,
`Optimism.sol`, `Gnosis.sol`, `Unichain.sol`, …). `Base.sol` lists `PSM3` at
`0x1601843c5E9bC251A3272907010AFa41Fa18347E`, matching the POC's constant exactly — so again
the POC is right and Sepolia simply has nothing.

**Recommended action: drop `SusdsAdapter` from the Sepolia deployment.** Do not mock it. A
PSM3 mock would have to implement `previewSwapExactIn`, `swapExactIn` and `swapExactOut`
across a three-asset matrix, plus mock USDS and sUSDS tokens behind it — and having built all
that, the thing it would demonstrate is a swap against inventory we invented. `Addresses.sol`
already records that Sky-direct "DOES NOT EXIST ON BASE" (sUSDS there is a bridged ERC-20
whose `deposit`/`asset` revert), so this venue was already the weaker of the two AYC arms on
mainnet. Losing it on testnet costs the deployment nothing it was relying on.

The AYC surface survives via §4, which is the arm the POC already chose on depth.

## §4 — The Morpho vault: Blue is live, the ERC-4626 layer is not

`MORPHO_PRIME_USDC` (Steakhouse Prime USDC) has no code on Base Sepolia, which is expected —
it is a curated mainnet vault with a real curator and half a billion dollars in it.

What *is* live is Morpho Blue itself, at the same address it uses everywhere:
`0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`, 15,623 bytes. This is confirmed as the official
deployment two ways: its `owner()` returns `0x937Ce2d6c488b361825D2DB5e8A70e26d48afEd5`, and
Morpho's own deployment repo (`morpho-org/morpho-blue-deployment`) has a
`script/morpho/config/base-sepolia.json` naming that same owner, plus a committed
`broadcast/DeployMorpho.sol/84532/run-latest.json` whose calls all target that address. The
AdaptiveCurveIRM from that same broadcast is live too
(`0x46415998764C29aB2a25CbeA6254146D50D22687`, 2,323 bytes).

But there is **no MetaMorpho factory on Base Sepolia**. That repo has
`DeployMetaMorphoFactory` broadcasts for chains `1`, `5` and `11155111` only — chain `84532`
is absent, even though its *config* file exists. So there is no supported route to a curated
ERC-4626 vault over Blue on this testnet.

**Recommended action: deploy a plain ERC-4626 vault over Sepolia USDC.** This is the single
cheapest substitution on the page, because `ERC4626Adapter` was already built for it. Quoting
its own header: the vault "is a constructor argument, so Moonwell, Euler or a second Morpho
vault need no new contract." The only constraint the adapter enforces is at construction:

```sol
address a = IERC4626(vault_).asset();
if (a != Addresses.USDC) revert AssetMismatch(Addresses.USDC, a);
```

So the substitute must satisfy: `asset()` returning Sepolia USDC, plus `deposit`, `withdraw`
(exact-asset-out — this is the primitive, per `BaseAYCAdapter.withdrawExact`), `balanceOf`,
`previewRedeem` and `maxWithdraw`. An unmodified OpenZeppelin `ERC4626` gives all six
correctly. **No first-party code changes at all** — just a different constructor argument.

Note this actually *improves* one thing. `Addresses.sol` and `ERC4626Adapter.withdrawableNow`
both carry a measured caveat that Morpho Vaults V2 returns `maxWithdraw`/`maxRedeem` of `0`
while `withdraw` succeeds, making the venue's liquidity bound unobservable. A conformant OZ
vault reports `maxWithdraw` honestly, so `withdrawableNow()` becomes meaningful on Sepolia
where it is a known lie on mainnet.

The trade-off: a self-deployed vault yields nothing, so AYC yield accrual has to be simulated
by donating USDC to the vault. That is adequate for exercising `markYield` and the
`maxGainBps` plausibility ceiling, which is what the AYC arm needs to demonstrate.

## §5 — The undeclared twelfth dependency: Yearn's TokenizedStrategy singleton

**This will break a naive deploy and is not in `Addresses.sol`.**

`MetaVifiFloatStrategy` extends Yearn's `BaseStrategy`, which forwards everything it does not
implement — `deposit`, `withdraw`, `maxWithdraw`, `report` — by `delegatecall` to a hardcoded
singleton. The vendored copy pins:

```
lib/tokenized-strategy/src/BaseStrategy.sol:112-113
    // NOTE: This is a holder address based on expected deterministic location for testing
    address public constant tokenizedStrategyAddress =
        0x2e234DAe75C793f67A35089C9d99245E1C58470b;
```

That is a **Foundry test address** — the address a `forge` test contract deploys to at a
particular nonce. It has **no code on Base Sepolia**, and it cannot be made to: reaching it
by `CREATE` requires controlling `0x7FA9385bE102ac3EAc297483Dd6233D62b3e1496`, for which no
key exists.

The POC papers over this in tests with `vm.etch` — `test/TokenizedStrategyBootstrap.sol:27`
declares that same constant and `_standUpTokenizedStrategy()` etches a freshly deployed
singleton onto it. `test/FloatStrategy.t.sol:130` even asserts the etch landed. **`vm.etch`
does not exist outside a test VM.** Deployed to Sepolia unchanged, `MetaVifiFloatStrategy`
would deploy successfully and then fail on every delegated call, because the strategy's whole
ERC-4626 surface lives behind that address.

There are two ways out, and they differ in an important way:

1. **Point at the live singleton.** A real TokenizedStrategy **is** deployed on Base Sepolia
   at `0xD377919FA87120584B21279a491F82D5265A139c` (16,145 bytes). Verified: `apiVersion()`
   returns `"3.0.4"` and `FACTORY()` returns `0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F` —
   the very Yearn factory in row 9. This is genuinely rented infrastructure, consistent with
   the POC's thesis. **Catch: a version mismatch.** The vendored
   `lib/tokenized-strategy/src/TokenizedStrategy.sol` is `API_VERSION = "3.1.0"` (submodule
   pinned at `90514f1`, 2026-06-19), while the live singleton is `3.0.4`. The delegated
   storage layout and ABI must be checked before trusting this.
2. **Deploy our own 3.1.0 singleton** and patch the constant to its address. Matches the
   vendored code exactly, at the cost of one more deployed contract and of no longer renting
   this piece.

Either way, **the vendored `BaseStrategy.sol` constant must be edited**, since it is
`constant` rather than constructor-set. That is a change to a submodule file, which needs a
deliberate decision about how to carry it (patch file, fork, or a first-party `BaseStrategy`
descendant).

Recommend option 1 if the ABI check passes, since it keeps the rental thesis intact; option 2
otherwise.

## §6 — Hook mining and linked libraries: both fine, one is actively easier

**Hook mining works unchanged.** `SSAMMHook` encodes its permission bits in its address, mined
as a CREATE2 salt through the deterministic-deployment proxy. That proxy is live on Base
Sepolia at `0x4e59b44847b379578588920cA78FbF26c0B4956C` and its runtime bytecode is
**byte-identical** to the pin in `test/Addresses.t.sol:79`:

```
0x7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035
  828234f58015156039578182fd5b8082525050506014600cf3
```

Since the proxy is the deployer, `msg.sender` inside a mined hook's constructor is the same on
Sepolia as on the mainnet fork (D28), so mined salts behave identically. One requirement
carries over from `foundry.toml`: `bytecode_hash = "none"` must stay set for CREATE2
deployment, so initcode is deterministic across machines.

**Linked libraries get *easier*, not harder.** `foundry.toml:56-58` records the ordering
constraint — `TerminationLib` reaches `AirlockLib.pullVpamm`, so the library itself must be
linked against `AirlockLib` before `MetaVifi` links against either. Nothing about Sepolia
disturbs that ordering; the documented three-step `forge create` sequence applies verbatim.

Better, `foundry.toml` also warns to "avoid in-script forking as the default: only
`createSelectFork` when NOT anvil / NOT test / NOT script context (Foundry treats in-script
forking as multi-chain execution, **which breaks linked libraries**)." A real Base Sepolia
deploy broadcasts against a live RPC and forks nothing — so the exact hazard that constrains
the fork-test setup does not arise. This is the one area where deploying to Sepolia is
simpler than the current fork harness.

---

## What the smallest deployable subset looks like

**A cNGN currency is launchable on Base Sepolia**, with the fiat token and its rate source
mocked and one AYC venue dropped. Concretely:

**Rented unchanged (5 of 11) — no code change beyond the address constants:**
- `USDC` → `0x036CbD53842c5426634e7929541eC2318f3dCF7e` (Circle faucet)
- `POOL_MANAGER` → `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408`
- `POSITION_MANAGER` → `0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80`
- `YEARN_FACTORY` → `0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F` (**identical address**)
- `CREATE2_PROXY` → unchanged, byte-identical

**Rented with a caveat (1):**
- Yearn `TokenizedStrategy` → `0xD377919FA87120584B21279a491F82D5265A139c`, pending the
  3.0.4-vs-3.1.0 ABI check (§5). Requires editing a vendored `constant` either way.

**Must be deployed by us (3 small contracts):**
1. **Mock NGN/USD aggregator** — `decimals()` + `latestRoundData()`. Passed to
   `ChainlinkRateSource` as a constructor arg; no first-party change.
2. **Mock cNGN** — 6-dp ERC-20 with an open `mint`. Only the `Addresses.CNGN` constant moves.
   Swappable for the real token the day the operator whitelists a deployer.
3. **Plain ERC-4626 USDC vault** — unmodified OpenZeppelin. Passed to `ERC4626Adapter` as a
   constructor arg; no first-party change. Yield simulated by donation.

**Dropped (1 venue, 3 addresses):**
- `SusdsAdapter` and its `USDS` / `SUSDS` / `PSM3` trio. Sky has no testnet. Mocking a
  three-asset PSM to swap against invented inventory proves nothing (§3).

**What this subset still demonstrates end-to-end:** genesis and currency registration, the
vpAMM position minted through the real Uniswap v4 PositionManager, the SSAMM hook at a mined
address against the real PoolManager, expansion/contraction, the float pair as a real Yearn
tokenized strategy against the real Yearn factory, and the AYC arm through the real
`ERC4626Adapter` including `markYield` and the `maxGainBps` ceiling.

**What it does not demonstrate:** a second AYC venue (so the deferred per-adapter caps,
haircuts and Curator admission stay untested), a real fiat token's transfer restrictions —
the real cNGN is an upgradeable proxy with blacklisting and whitelist gates that a plain mock
does not reproduce — and a real oracle's staleness and lag behaviour, since a mock feed is
never actually stale.

**The single biggest blocker is obtaining a cNGN balance.** It is the only item on this page
that cannot be resolved by writing code: the token is live on Base Sepolia, but its mint is
permissioned and refuses even its own `owner()`, and `deal`-style impersonation does not exist
off-fork. Everything else is either already live or mockable unilaterally. Treat the
operator-whitelisting request as the long-pole item and start it now; ship against a mock in
the meantime.
