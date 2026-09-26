# Reclaim verifier sources

Reclaim.sol, Claims.sol, BytesUtils.sol, Random.sol, and StringUtils.sol are copied
without semantic changes from reclaimprotocol/reclaim-verifier-foundry at
`f53b34e3f0caceadcfd064af48fd15fdf3bb8ddd` (formatting may differ).
https://github.com/reclaimprotocol/reclaim-verifier-foundry/tree/f53b34e3f0caceadcfd064af48fd15fdf3bb8ddd/src

ECDSA.sol is the OpenZeppelin 5.6.0 copy carried by the earlier MVP.
The verifier is read-only. The previous MVP copy added a global consumed-proof
mapping; that change is removed. OracleZk prevents replay per currency with strictly
increasing signed timestamps, so a new observation of an unchanged page remains valid.

Production uses an official deployed verifier. This source provides its ABI and the
local signature-verification fixture. No deployment script creates a private verifier
or assigns ViFi an attestor key.
