# ViFi Protocol

ViFi brings emerging-market currencies on-chain. Each currency lives in one Virtual Fiat Environment inside one custody contract, `MetaVifi`, on Uniswap v4.

## Documentation

- Specs and maths: [protocol_design_docs](https://github.com/ViFiLabs/protocol_design_docs)
- Deployment runbook, setup and commands: [script/README.md](./script/README.md)
- Other notes: [docs/](./docs)
- Audit readiness: [AUDIT_READINESS.md](./AUDIT_READINESS.md)

## Build and test

Install Foundry at the version that CI pins, then:

```bash
git submodule update --init --recursive
make install     # git hooks
make build       # compile, with contract sizes
make test        # forge test --isolate
make coverage    # line coverage of src/
```

The fork tests need `RPC_BASE` in `.env`: an archive-capable Base mainnet RPC URL.
Deployment steps are in [script/README.md](./script/README.md).
