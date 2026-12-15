---
name: deploy-release
description: Use when running an official ViFi deployment from a release tag - deploying a vX.Y.Z to a chain (or a vX.Y.Z-rc.N to Base Sepolia), handing currency admissions to the Curator Safe, or recording a deployment in broadcast/ and deployments/.
---

# Deploying a release

Official deployments run only from a release-please tag. The tag is the code; `broadcast/` is what it produced; the Safes own everything after genesis. Runbook: `script/README.md`. Rules: AGENTS.md "Deployments".

## 1. Check out the tag

- `git fetch --tags`, and confirm `vX.Y.Z` exists and is on `main`: `git merge-base --is-ancestor vX.Y.Z origin/main`.
- `git switch -c deploy/vX.Y.Z-<chainId> vX.Y.Z`, then `git submodule update --init --recursive`.
- `make check-release` (every broadcast recipe runs it) stops on anything but this: HEAD on `vX.Y.Z` (or on later commits that change only the deploy records), `origin/main` fetched, a clean tree (dirty submodules and CRLF `.sol` files count), and the forge version `buildspecs` pin. For Base mainnet pass `RELEASE_COMMIT=<hash>`, copied from the release PR and not read from this checkout, and `BUILD_DIGEST=<hex>`, the `build digest:` line from the merge gate log of that commit. Base mainnet also needs `CHECK_RPC_URL_8453` in `.env`, a second RPC from another provider. `make check-inputs` refuses any pasted address or name that is not the shape it claims.
- **Rehearsing unmerged code (Base Sepolia only).** Cut a release-candidate tag `vX.Y.Z-rc.N` from the PR branch and deploy from it, so the deploy still comes from a tag. `X.Y.Z` is the version of the open release PR and `N` counts from 1; push the tag without a GitHub release. Use the branch `deploy/vX.Y.Z-rc.N-84532` for its record, push it, and never open a PR to merge it: it holds unmerged code. Never run an rc tag on Base mainnet. An rc tag is not on `main`, and on Base Sepolia `make check-release` only warns `no vX.Y.Z release tag is reachable from HEAD` for it. Check by hand that `git describe --tags --exact-match` prints the rc tag and the tree is clean. On Base mainnet the same message is an error.
- **Stop** if the tagged config is missing what the deploy reads: `[governance.<chainId>]` in `config.toml`, and each currency's `[currency.<chainId>]` with a real `rwa` (a zero address means its testnet mock was never recorded). That needs a new release, not an edit here.

## 2. Phase 1: genesis (deployer, any key)

- `make deploy-vifi-simulate CHAIN_ID=<id> USDC=<..>`, read the output, then `make deploy-vifi …`. If the run stops part way, use `make deploy-vifi-resume` with the same arguments and never `deploy-vifi` again (`script/README.md`, "If genesis stops part way").
- **Verify the result before anything is funded.** `make verify-genesis CHAIN_ID=<id>` checks every created contract and library against the build, the pointers, the pinned third-party addresses (USDC on Base, PoolManager, Permit2, and the Reclaim verifier of every bound proof request, each against `script/helpers/Addresses.sol`), the governance that the gate, keeper and vault hold as an immutable, and the five roles (the deploy key must hold none), and replays every governance event (each must come from genesis or a Safe execution, and no account may hold a role the config does not give it). It also prints the live Curator execution delay and the role grant delay of each role as `note:` lines; compare them with the delays you meant to set. On Base Sepolia the USDC is a mock and is compared with the record only. Do not go on if it prints an error.
- Read addresses from `broadcast/DeployVifi.s.sol/<id>/run-latest.json`, never from `output/`: `MetaVifi`, `VifiKeeper`, `VifiUSDC` (vifiUSDC), `OracleGate`, `VifiGovernance`.
- **The lens, straight away.** `make deploy-lens-simulate CORE=<MetaVifi>`, then `make deploy-lens …`. It is read-only and needs no currency registered.

## 2b. Phase 1b: role delays (Owner and Admin Safes)

- No delay is in config. Genesis leaves every role at delay 0. Straight after `verify-genesis`, and before any Curator proposal, run `make propose-set-role-delays CORE=<MetaVifi> CURATOR_DELAY=86400 ROLE_GRANT_DELAY=86400` (`script/README.md`, Step 1b). Mainnet and Base Sepolia take the same two ruled values: Curator delay 86400 (1 day) and role grant delay 86400 (1 day). Do not pass another value. The Admin and the Owner keep no execution delay: each is a Safe, and its signing round is its delay.
- It writes an Owner batch (`grantRole` for the Curator; an increase applies at once) and an Admin batch (`setGrantDelay` for the five roles; applies five days later). The signers run them. The deploy does not wait for the five days: only future role grants do. The Curator actions of the first deployment are scheduled together and executed together one day later, the same path with no currency or several. Until the Owner batch has run, the Curator acts with no delay: do not propose a currency, a venue or any other Curator call first.
- Confirm on chain: `getAccess(1, <Curator Safe>)` shows `currentDelay` equal to the Curator delay. After five days `getRoleGrantDelay` shows 86400 for each role. Every later tool reads these live values.

## 3. Phase 2: currencies

1. **Float.** `make fund-float LP_VAULT=<vifiUSDC> FLOAT_AMOUNT=<raw 6 dp> LP_ACCOUNT=<lp>`. The float pays 90% of each provision's USDC (`U_vifi`); the Issuer pays the other 10% and all of the rwaFiat. The float must also stay above `navL() / 100`, and the vault takes its entry fee out of the deposit, so the four shipped currencies need at least 578,720 USDC (`578720000000`). The amount has no default (`script/README.md`, Step 4).
2. **Per currency, the Issuer's approvals.** `make approve-issuer CURRENCY=<c>`. It sends and signs nothing, and no Issuer keystore exists on the operator machine. It writes the two exact Permit2 approvals (the USDC stake and the rwaFiat seed): for an account Issuer `output/issuer/<chainId>/<c>-approve-permit2.json`, for a Safe Issuer a Safe batch. Hand the file to the file's `issuer`, who sends the two calls from its own wallet (a Safe's owners import the batch and execute it). Read both allowances back on-chain before the proposal. The USDC allowance is one per Issuer and `approve` sets it, so for several currencies of one Issuer run it for the next currency only after the previous one is admitted.
3. **Per currency, deploy hooks, then the Issuer's permit.** `make deploy-currency-hooks-simulate KEEPER=<..> CURRENCY=<c>`, then `make deploy-currency-hooks …`. Record both hook addresses *and* both salts from the broadcast - the proposal recomputes each address from its salt and refuses a mismatch. The recipe also archives `run-latest.json` to `<c>.json` in the same directory, since every currency reuses this script; commit that archive, not only the last currency's `run-latest.json`. If it reverts with `"create2 proxy"` (a front-runner copied the calldata), rerun with `SSAMM_SALT=<..> VARQ_SALT=<..>` set to the salts it printed, to reuse that deploy instead of mining past it. The permit signs the hook addresses, so it comes after the hooks: `make sign-issuer-permit KEEPER=<..> CURRENCY=<c> SSAMM_HOOK=<..> VARQ_HOOK=<..> SSAMM_SALT=<..> VARQ_SALT=<..> PERMIT_DEADLINE=<unix seconds>`. It signs nothing, for any Issuer. It recomputes both hooks' CREATE2 addresses from the salts and refuses to write a mismatch. It writes `output/permits/<chainId>/<c>.json` with an empty `signature`, and `<c>.typed-data.json`, the typed data to sign. Hand the typed data to the Issuer: an account signs it in its own wallet (`eth_signTypedData_v4`), a Safe's owners sign it as a Safe message. Paste the 65-byte signature into the permit's `signature` field (a Safe that approved the digest on-chain leaves it empty). Do not run `sign-issuer-permit` again afterwards: a run empties the signature. One Permit2 batch signature covers the USDC stake and the seed. The deadline must outlast the Curator's delay.
4. **Propose admission.** `make propose-currency-admission KEEPER=<..> CURRENCY=<c> SSAMM_HOOK=<..> VARQ_HOOK=<..> SSAMM_SALT=<..> VARQ_SALT=<..>`. It sends nothing and checks the hooks, float, Issuer approvals, balances and permit, and Curator calls. Read the source commit and config hash in its output.
5. **Hand off.** Give the Curator Safe signers the Safe address, the three calls in order (`registerCurrency`, `bindProofRequest`, `createCurrency`), the currency id `keccak256("<CODE>")`, and the Issuer's USDC stake and seed amounts. An immediate Curator imports `<c>-admission.curator.json`. A delayed Curator imports `<c>-admission.schedule.curator.json`, waits the delay the proposal printed (read from the live Curator role), then imports `<c>-admission.execute.curator.json` from the same Safe. Each signer runs `make safe-tx-hash BATCH=<file> SAFE_NONCE=<nonce>` and signs only if the device shows the same hash.
6. **Confirm and record.** `cast call <MetaVifi> "navLP(bytes32)(uint256)" <id>` is non-zero once executed. Record the Safe and on-chain transaction hashes for each step, chain ID, targets, created addresses, and observed result.

A batch that sits unexecuted can be regenerated with the same hooks. The proposal run deploys nothing. Each batch description carries the source commit and the config hash: tell the signers to compare them with the proposal output, so an older import is not executed by mistake.

Both commands read the `OracleGate` from the keeper's factory, so they take no `ORACLE_GATE`. Every address you pass (`KEEPER`, `CORE`, `GOVERNANCE`, `LP_VAULT`, `ADAPTER`, and `ORACLE_GATE` for a rebind or a retune) is checked against the genesis record and the build. Take it from the record, not from chat or an issue.

## 3b. AYC venues (when the release lists one)

1. `make deploy-ayc-adapter CORE=<MetaVifi> VENUE=<venue>`. The zero address takes the network default. Any other venue must be in `[ayc.venues.<chainId>].approved` in the tagged `config.toml`.
2. `make propose-list-adapter CORE=<MetaVifi> ADAPTER=<adapter>`, then hand the batch to the Curator Safe.

## 4. Record

- Update `deployments/<id>.md`: addresses, currency ids, Safe transaction hashes.
- Commit `broadcast/**/<id>/run-latest.json`, every `broadcast/DeployCurrencyHooks.s.sol/<id>/<currency>.json` archive, and `deployments/<id>.md`: `chore: record vX.Y.Z deployment on <id>` (`vX.Y.Z-rc.N` for a rehearsal).
- Open the PR with the `create-pr` skill, base `main`. It is merged, not squashed, so the record's parent is the tag.
