// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Canonical third-party contract addresses, one constant per chain.
/// @dev These are facts about other protocols, not tunable config: their values are fixed by
/// their issuers, never operator-controlled, so they live as compile-time constants (checksummed
/// by the compiler) rather than in `config.toml`. Add an address HERE, not inline in a script,
/// and only for chains `Chains.sol` can resolve. Constant names are keyed by canonical chain
/// NAME: `<THING>_<CHAIN_NAME>`.
library Addresses {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            USDC                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // https://basescan.org/address/0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913
    address internal constant USDC_BASE = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    // https://sepolia.basescan.org/address/0x036CbD53842c5426634e7929541eC2318f3dCF7e
    address internal constant USDC_BASE_SEPOLIA = 0x036CbD53842c5426634e7929541eC2318f3dCF7e;
}
