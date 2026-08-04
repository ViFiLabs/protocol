// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Canonical third-party contract addresses and chain ids, one constant per chain.
/// @dev These are facts about other protocols, not tunable config: their values are fixed by
/// their issuers, never operator-controlled, so they live as compile-time constants (checksummed
/// by the compiler) rather than in `config.toml`. Add an address HERE, not inline in a script,
/// and only for chains the Makefile's RPC_URL_<id> table covers. Constant names are
/// `<THING>_<CHAIN>` after the chain's common name.
library Addresses {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Chain ids                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // Defined once here per the shared-constants rule; the Makefile's
    // RPC_URL_<id> table mirrors these on the invocation side.
    uint256 internal constant BASE_CHAIN_ID = 8453;
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            USDC                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // https://basescan.org/address/0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913
    address internal constant USDC_BASE = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    // https://sepolia.basescan.org/address/0x036CbD53842c5426634e7929541eC2318f3dCF7e
    address internal constant USDC_BASE_SEPOLIA = 0x036CbD53842c5426634e7929541eC2318f3dCF7e;
}
