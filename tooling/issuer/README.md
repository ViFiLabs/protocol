# Issuer page

`index.html` lets a currency Issuer send its two Permit2 approvals and sign its admission permit from a browser wallet. It is one file with no build step and no outside code. The page makes no network request. It reads the JSON files that `make approve-issuer` and `make sign-issuer-permit` write, and it talks to the wallet through `window.ethereum`.

Wallets do not inject into `file://` pages, so serve the folder and open it over `http://localhost`:

```
cd tooling/issuer
python3 -m http.server 8000 --bind 127.0.0.1
```

Then open `http://localhost:8000/`. Stop the server with Ctrl+C when you finish.

The Issuer's steps are in [Approve Permit2 and sign the admission permit in a browser](../../docs/runbooks/issuers/approve-and-sign-in-the-browser.md).

`test/tooling/test_issuer_page.py` tests the decoder and the refusals. The page's `PURE` block holds that code. Change the `TYPES` table in the page whenever `TYPED_DATA_TYPES` in `script/helpers/Permit2Digest.sol` changes: the test fails when they differ.
