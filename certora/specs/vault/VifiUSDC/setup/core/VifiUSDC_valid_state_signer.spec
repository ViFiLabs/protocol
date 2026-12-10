// The valid-state lane's signature recovery, as a methods entry: the vault's valid-state runner imports this file.

methods {
    // SAFE: free as the prover's own ecrecover; dropping its malleable-s and zero-signer refusals only adds paths
    function ECDSA.recover(bytes32 hash, uint8 v, bytes32 r, bytes32 s) internal returns (address)
        => vuRecoverCVL(hash, v, r, s);
}

// The address a signature recovers to: a fixed function of the signed hash and the signature, as ecrecover is.
persistent ghost ghostVuRecoveredSigner(bytes32, uint8, bytes32, bytes32) returns address;

// The signer a permit's signature recovers, never the vault's own address.
function vuRecoverCVL(bytes32 hash, uint8 v, bytes32 r, bytes32 s) returns address {
    address signer = ghostVuRecoveredSigner(hash, v, r, s);
    require(signer != _VifiUSDC,
        "UNSAFE: the recovered signer is never the vault; nothing in the free recovery rules out the vault's address");
    return signer;
}
