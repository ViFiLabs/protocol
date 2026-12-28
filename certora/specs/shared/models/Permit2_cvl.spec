// Canonical Permit2 as VifiKeeper calls it at genesis: its gates kept, the signature a free verdict per owner.

import "../tokens/erc20.spec";

// SCOPE: one Permit2 answers every call, the keeper's immutable permit2; its nonces and verdicts are not keyed by it.
methods {
    // ASSERT: the gate is Permit2's own (SignatureTransfer._permitTransferFrom); a short owner reverts each pull
    // TRUSTED: canonical Permit2 verifies the owner's signature; here it is a verdict fixed per owner and witness
    // SAFE: at most two transfers; the one caller builds a batch of two (VifiKeeper._pullIssuer).
    // TRUSTED: Permit2 moves exactly the requested amount or reverts, so INV-K03's USDC rise holds by construction
    function _.permitWitnessTransferFrom(
        ISignatureTransfer.PermitBatchTransferFrom permit,
        ISignatureTransfer.SignatureTransferDetails[] transferDetails,
        address owner,
        bytes32 witness,
        string witnessTypeString,
        bytes signature
    ) external with (env e)
        => permitWitnessTransferFromPermit2CVL(e, calledContract, permit, transferDetails, owner, witness)
        expect void UNRESOLVED;
}

// Whether the owner's signature over a witness verifies. Free: the scene does not compute EIP 712 digests.
persistent ghost mapping(address => mapping(bytes32 => bool)) ghostPermit2SignatureValid;

// Whether an owner's unordered nonce is spent: Permit2's nonce bitmap, one flag per nonce. Free at rule entry.
persistent ghost mapping(address => mapping(uint256 => bool)) ghostPermit2NonceUsed;

// What the batch was asked: the count of pulls, and the owner and witness of the latest.
persistent ghost mathint ghostPermit2Calls {
    init_state axiom ghostPermit2Calls == 0;
    // SAFE: a count of calls is never negative
    axiom ghostPermit2Calls >= 0;
}

persistent ghost address ghostPermit2LastOwner;

persistent ghost bytes32 ghostPermit2LastWitness;

// One transfer of the batch: refused above the permitted amount, skipped at zero, else a transferFrom with Permit2
// as the spender, which reverts when the owner is short (SignatureTransfer._permitTransferFrom).
function pullPermit2CVL(address permit2, address token, uint256 permitted, address owner, address to, uint256 amount) {
    if (amount > permitted) {
        revert("InvalidAmount");
    }
    if (amount != 0) {
        if (
            ghostERC20Balances128[token][owner] < to_mathint(amount)
            || (ghostERC20Allowances256[token][owner][permit2] != max_uint256
                && ghostERC20Allowances256[token][owner][permit2] < to_mathint(amount))
        ) {
            revert("TRANSFER_FROM_FAILED");
        }
        require(transferFromERC20CVL(token, permit2, owner, to, amount),
            "ASSERT: the token's transferFrom returns true");
    }
}

function permitWitnessTransferFromPermit2CVL(
    env e,
    address permit2,
    ISignatureTransfer.PermitBatchTransferFrom permit,
    ISignatureTransfer.SignatureTransferDetails[] transferDetails,
    address owner,
    bytes32 witness
) {
    require(transferDetails.length <= 2, "SCOPE: the one caller builds a batch of two (VifiKeeper._pullIssuer)");
    if (
        to_mathint(e.block.timestamp) > to_mathint(permit.deadline)
        || permit.permitted.length != transferDetails.length
        || ghostPermit2NonceUsed[owner][permit.nonce]
        || !ghostPermit2SignatureValid[owner][witness]
    ) {
        revert("SignatureExpired, LengthMismatch, InvalidNonce or an invalid signature");
    }
    ghostPermit2NonceUsed[owner][permit.nonce] = true;
    ghostPermit2Calls = ghostPermit2Calls + 1;
    ghostPermit2LastOwner = owner;
    ghostPermit2LastWitness = witness;
    if (transferDetails.length > 0) {
        pullPermit2CVL(permit2, permit.permitted[0].token, permit.permitted[0].amount, owner,
            transferDetails[0].to, transferDetails[0].requestedAmount);
    }
    if (transferDetails.length > 1) {
        pullPermit2CVL(permit2, permit.permitted[1].token, permit.permitted[1].amount, owner,
            transferDetails[1].to, transferDetails[1].requestedAmount);
    }
}
