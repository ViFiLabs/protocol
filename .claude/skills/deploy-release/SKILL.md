---
name: deploy-release
description: Use when running an official ViFi deployment from a release tag - deploying a vX.Y.Z to a chain, handing currency admissions to the Curator Safe, or recording a deployment in broadcast/ and deployments/.
---

# Deploying a release

Official deployments run only from a release-please tag. The tag is the code; `broadcast/` is what it produced; the Safes own everything after genesis. Runbook: `script/README.md`. Rules: AGENTS.md "Deployments".

## 1. Check out the tag

- `git fetch --tags`, and confirm `vX.Y.Z` exists and is on `main`: `git merge-base --is-ancestor vX.Y.Z origin/main`.
- `git switch -c deploy/vX.Y.Z-<chainId> vX.Y.Z`, then `git submodule update --init --recursive`.
- **Stop** if `git describe --exact-match --tags HEAD` is not `vX.Y.Z`, or `git status --porcelain` shows anything, dirty submodules included.
- **Stop** if the tagged config is missing what the deploy reads: `[governance.<chainId>]` in `config.toml`, and each currency's `[currency.<chainId>]` with a real `rwa` (a zero address means its testnet mock was never recorded). That needs a new release, not an edit here.

## 2. Phase 1: genesis (deployer, any key)

- `make deploy-vifi-simulate CHAIN_ID=<id> USDC=<..> VAULT=<..>`, read the output, then `make deploy-vifi …`.
- Read addresses from `broadcast/DeployVifi.s.sol/<id>/run-latest.json`, never from `output/`: `MetaVifi`, `VifiKeeper`, `MetaVifiFloatStrategy` (vifiUSDC), `OracleGate`, `VifiGovernance`.
- **The lens, straight away.** `make deploy-lens-simulate CORE=<MetaVifi>`, then `make deploy-lens …`. It is read-only and needs no currency registered.
- Confirm on-chain that the deploy key holds no role and each Safe holds its own (role ids: admin 0, curator 1, allocator 2, guardian 3, owner 4): `cast call <governance> "hasRole(uint64,address)(bool,uint32)" <role> <address> --rpc-url <rpc>`.

## 3. Phase 2: currencies

1. **Float.** `make fund-float STRATEGY=<vifiUSDC> FLOAT_AMOUNT=<sum of provisions, 6 dp> LP_ACCOUNT=<lp>`.
2. **Per currency, the Issuer's approval.** `make approve-issuer KEEPER=<..> CURRENCY=<c> ISSUER_ACCOUNT=<issuer>`, signed by the file's `issuer`.
3. **Per currency, deploy hooks.** `make deploy-currency-hooks-simulate KEEPER=<..> CURRENCY=<c>`, then `make deploy-currency-hooks …`. Record both hook addresses *and* both salts from the broadcast - the proposal recomputes each address from its salt and refuses a mismatch. The recipe also archives `run-latest.json` to `<c>.json` in the same directory, since every currency reuses this script; commit that archive, not only the last currency's `run-latest.json`. If it reverts with `"create2 proxy"` (a front-runner copied the calldata), rerun with `SSAMM_SALT=<..> VARQ_SALT=<..>` set to the salts it printed, to reuse that deploy instead of mining past it.
4. **Propose admission.** `make propose-currency-admission KEEPER=<..> ORACLE_GATE=<..> CURRENCY=<c> SSAMM_HOOK=<..> VARQ_HOOK=<..> SSAMM_SALT=<..> VARQ_SALT=<..>`. It sends nothing and checks the hooks, float, Issuer allowance, and Curator calls. Read the source commit and config hash in its output.
5. **Hand off.** Give the Curator Safe signers the Safe address, the three calls in order (`registerCurrency`, `bindProofRequest`, `createCurrency`), the currency id `keccak256("<CODE>")`, and the Issuer seed amount. An immediate Curator imports `<c>-admission.curator.json`. A delayed Curator imports `<c>-admission.schedule.curator.json`, waits the configured delay, then imports `<c>-admission.execute.curator.json` from the same Safe.
6. **Confirm and record.** `cast call <MetaVifi> "navLP(bytes32)(uint256)" <id>` is non-zero once executed. Record the Safe and on-chain transaction hashes for each step, chain ID, targets, created addresses, and observed result.

A batch that sits unexecuted can be regenerated with the same hooks. The proposal run deploys nothing.

## 4. Record

- Update `deployments/<id>.md`: addresses, currency ids, Safe transaction hashes.
- Commit `broadcast/**/<id>/run-latest.json`, every `broadcast/DeployCurrencyHooks.s.sol/<id>/<currency>.json` archive, and `deployments/<id>.md`: `chore: record vX.Y.Z deployment on <id>`.
- Open the PR with the `create-pr` skill, base `main`. It is merged, not squashed, so the record's parent is the tag.
