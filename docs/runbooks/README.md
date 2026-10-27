# Runbooks

Step-by-step procedures for running the ViFi protocol, one page per job. The pages are split by who reads them:

- **`signers/`**: for the signers on the Admin, Owner, Curator, Allocator and Guardian Safes. Each page needs only a browser, Safe{Wallet} and a hardware wallet: no repository checkout, terminal or code.
- **`operators/`**: for the engineers (proposers) who build Safe transactions, simulate them and run upkeep. These pages use the `make` targets and scripts in this repository. A signer who wants to build their own transaction follows these, at their own risk.

The lifecycle events these jobs belong to (what happens, in what order and why) are described in the [design docs runbooks](https://github.com/ViFiLabs/protocol_design_docs/tree/main/runbook). Official deployments follow [`script/README.md`](../../script/README.md).

Each page states the commit and network it was checked against. Contract addresses are read from the [deployment record](../../deployments/) for the network, not copied into a runbook. The one exception is the Safe addresses on signer pages: a signer types those in by hand, so the page shows them, and they must match the record's Governance table.

## By role

| Role | Start with |
|---|---|
| Any signer | [How to check and sign a ViFi Safe transaction](signers/how-to-sign.md) |
| Guardian signer | [Emergency pause](signers/emergency-pause.md), [Cancel a scheduled Curator action](signers/cancel-a-scheduled-action.md) |
| Owner signer | [Owner Safe: roles and fees](signers/owner.md) |
| Proposer (engineer) | [Prepare and post a ViFi Safe transaction](operators/prepare-a-safe-transaction.md) |
