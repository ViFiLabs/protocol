# Approve Permit2 and sign the admission permit in a browser

**For:** the Issuer of a currency, when the Issuer is an account with a browser wallet (MetaMask or similar).
**You need:** a browser with your wallet, `python3`, the page `tooling/issuer/index.html`, and the JSON files from the operator. You do not need a terminal for the protocol or a key file.
**Checked against:** `main` at `bd9e109`, Base Sepolia. The same page serves Base mainnet.

A Safe Issuer cannot use this page. A Safe imports the batch `<currency>-approve-permit2.issuer.json` in its Safe app and signs the typed data as a Safe message. See [`script/README.md`](../../../script/README.md), steps 5 and 6b.

The page does two jobs:

1. It sends the two exact Permit2 approvals (step 5 of the deployment runbook).
2. It signs the admission permit, an EIP-712 typed-data message (step 6b).

The approvals alone move nothing. The permit lets the `VifiKeeper` pull the USDC stake and the rwaFiat seed once, for exactly the currency in the file. The signature costs no gas and sends no transaction.

## What the operator gives you

| File | From | When |
|---|---|---|
| `<currency>-approve-permit2.json` | `make approve-issuer` | Step 5. It needs no hooks. |
| `<currency>.json` and `<currency>.typed-data.json` | `make sign-issuer-permit` | Step 6b, after the hooks are deployed. |

The files hold no secret. Take the page from the release tag the deployment uses, not from a branch.

## Step 1: Open the page

1. Put `index.html` in an empty folder, or use `tooling/issuer/` of a checkout.
2. In that folder, run `python3 -m http.server 8000 --bind 127.0.0.1`.
3. Open `http://localhost:8000/` in the browser that holds your wallet.

Wallets do not inject into a page opened from a `file://` path. The page makes no network request and loads no outside code. Its Content Security Policy blocks both. You can read the page source: it is one file.

## Step 2: Connect

1. Choose **Connect wallet**. Pick the Issuer account in the wallet.
2. Load a file in part 2 or 3. The page shows the chain the file names.
3. If the wallet is on another chain, choose **Switch wallet to chain N**. If the wallet does not know the chain, add it in the wallet first.

On Base mainnet the page shows a red banner. These steps then move real funds.

## Step 3: Send the two approvals

1. In part 2, pick `<currency>-approve-permit2.json` or paste it.
2. Read each call. The page shows the token address, the symbol and decimals the token reports, the exact amount, the spender (Permit2), and your balance and current allowance.
3. Check the token addresses against the operator's message. The symbol is text the token chooses, so trust the address.
4. Choose **Send call 1**. Confirm in the wallet. Wait until the page shows `confirmed`.
5. Choose **Send call 2** and do the same.

The page unlocks call 2 only when the allowance for call 1 equals its amount. When an allowance already equals the amount, the page says so, and you do not need to send that call again.

One USDC allowance serves every currency of an Issuer. Approve the next currency only after the first is admitted. If the operator admits two of your currencies together, the USDC call in the files is the sum of both stakes. Check that sum against the operator's message. Send these approvals before you load a permit in part 3, or reload the page first: the page compares the approvals with the loaded permit, and one permit covers one stake.

## Step 4: Sign the permit

1. In part 3, pick `<currency>.json` and `<currency>.typed-data.json`, or paste them.
2. Read the summary and the full table. Each row is a field the signature binds. Check these rows:
   - `spender` is the `VifiKeeper` in the [deployment record](../../../deployments/) for your chain.
   - `permitted[0]` is USDC and `permitted[1]` is your rwaFiat, with the amounts you expect.
   - `ssammHook` and `varqHook` are the hooks the operator announced.
   - `deadline` is the date the operator named.
3. If you have a checkout, run `make sign-issuer-permit` yourself with the same inputs. Compare the typed data to the operator's file. The two runs agree only if the hooks are the first-party ones.
4. Choose **Sign the typed data in the wallet**. A hardware wallet may show only hashes. The page table is the readable copy.
5. Copy the permit JSON or choose **Download**. Send it to the operator. It is the permit file with your signature in its `signature` field.

The operator puts that file at `output/permits/<chainId>/<currency>.json`. A new run of `make sign-issuer-permit` replaces the file and empties the signature. Sign again after such a run.

## What the page refuses

The page refuses to send or sign in these cases. It states the reason on the page.

| Refusal | Cause | Fix |
|---|---|---|
| The connected account is not the file's Issuer | The wallet holds another account. | Switch the account in the wallet. |
| The wallet is on chain X, the file is for chain Y | Wrong network. | Use **Switch wallet**. |
| Not an ERC-20 `approve`, spender not Permit2, value not 0, zero or unlimited amount, not exactly two calls | The file is not the one `make approve-issuer` writes. | Do not send. Ask the operator for a new file. |
| The type table differs, an unknown field, a bad value, or a wrong domain | The typed data is not the one `make sign-issuer-permit` writes. | Do not sign. Ask the operator for a new file. |
| The permit differs from the typed data, or the two files name different chains, Issuers or tokens | The files come from different runs. | Ask the operator for a matching pair. |
| An approval is above the permit's cap for that token | The approval is the sum for two currencies, and a permit for one of them is loaded. | Check the sum with the operator. Reload the page, then load only the approval file. For any other amount, do not send. |
| The deadline has passed | The permit is too old. | Ask the operator to run `make sign-issuer-permit` with a later `PERMIT_DEADLINE`. |
| The token details are not read | The wallet's chain has no such token, or the call failed. | Check the chain and the token address. |

## What the page does not check

- It does not recompute the EIP-712 digest. The permit file carries a `digest`, and the page does not compare it. The type table and the field checks above are its guard.
- It does not recompute the hooks. Only your own run of `make sign-issuer-permit` does that.
- It does not check the signature. `propose-currency-admission` checks it against the Issuer's address before it writes a batch.
- It reads token details through the wallet's RPC. A wallet on a bad RPC can show wrong numbers. Use the wallet's default network settings.
- It does not know the right `VifiKeeper`. You compare `spender` with the deployment record.
