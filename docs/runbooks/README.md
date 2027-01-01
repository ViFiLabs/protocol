# Runbooks

Step-by-step procedures for running the ViFi protocol, one page per job. The pages are split by who reads them:

- **`signers/`**: for the signers on the Admin, Owner, Curator, Allocator and Guardian Safes. Each page needs only a browser, Safe{Wallet} and a hardware wallet: no repository checkout, terminal or code.
- **`issuers/`**: for a currency Issuer that holds an account in a browser wallet. The page needs a browser, `python3` and the JSON files the operator hands over.
- **`operators/`**: for the engineers (proposers) who build Safe transactions, simulate them and run upkeep. These pages use the `make` targets and scripts in this repository. A signer who wants to build their own transaction follows these, at their own risk.

The lifecycle events these jobs belong to (what happens, in what order and why) are described in the [design docs runbooks](https://github.com/ViFiLabs/protocol_design_docs/tree/main/runbook). Official deployments follow [`script/README.md`](../../script/README.md).

Each page states the commit and network it was checked against. Contract addresses are read from the [deployment record](../../deployments/) for the network, never copied into a runbook, because a release can change them. A page names the contract or the Safe, and the reader takes the address from the current deployment at the top of the record, not from an older deployment further down. The same holds for a value built from an address, such as a Safe's domain hash or calldata that names a Safe. An address that no ViFi release changes, such as Safe's MultiSendCallOnly, may stay on a page.

The pages state what the code on `main` does. The top of a deployment record names the release that is live, so the deployed contracts can differ from `main` until the next genesis.

## By role

| Role | Start with |
|---|---|
| Currency Issuer (account) | [Approve Permit2 and sign the admission permit in a browser](issuers/approve-and-sign-in-the-browser.md) |
| Any signer | [How to check and sign a ViFi Safe transaction](signers/how-to-sign.md) |
| Guardian signer | [Emergency pause](signers/emergency-pause.md), [Cancel a scheduled Curator action](signers/cancel-a-scheduled-action.md), [Approve an oracle anchor reset](signers/approve-an-oracle-reset.md), [Terminate a currency](operators/terminate-a-currency.md) |
| Owner signer | [Owner Safe: roles and fees](signers/owner.md) |
| Allocator signer | [How to check and sign a ViFi Safe transaction](signers/how-to-sign.md). For `addDepth`, the proposer runs the price band rule and posts the band and the price it is centred on in the request; check the band against that reading. |
| Proposer (engineer) | [Read values the core has no getter for](operators/read-core-state.md), [Upgrade a contract](operators/upgrade-the-core.md), [Deploy and admission refusals](operators/deploy-refusals.md), [Prepare and post a ViFi Safe transaction](operators/prepare-a-safe-transaction.md) (including [the `addDepth` price band](operators/prepare-a-safe-transaction.md#step-2c-the-price-band-of-an-adddepth)), [Write down or remove a silent yield venue](operators/write-down-a-silent-venue.md), [Check a Uniswap protocol fee on a vpAMM (monitor only)](operators/respond-to-a-vpamm-protocol-fee.md), [Post the OTC desk's door prices](operators/post-otc-door-prices.md), [Terminate a currency](operators/terminate-a-currency.md), [Respond to a pending loss](operators/respond-to-a-pending-loss.md), [Respond to a shut share gate](operators/respond-to-a-shut-share-gate.md), [Respond to a short struck epoch](operators/respond-to-a-short-epoch.md) |
