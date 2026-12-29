Models of the tokens and of the token calls every scene makes.

Files:
- `SplitLeg_cvl.spec`: FT and RT: ERC20 legs on the shared token ledger whose mint and burn only their own core may
  call.
- `currency_library.spec`: v4's CurrencyLibrary pays a leg by an assembly call; this keeps that payment on the shared
  token ledger.
- `erc20.spec`: every token as one ERC20 ledger: balances, supply and allowances, no fee and no rebase.
- `erc6909.spec`: ERC6909 ledger: balances per token, owner and id, allowances per id, operators; the issuer answers its
  own entries.
- `safe_erc20.spec`: SafeERC20's transfers on the shared token ledger.
