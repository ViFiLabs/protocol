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
    // RPC_URL_<id> table mirrors these on the invocation side. Mainnet has
    // no id here on purpose: it is a fork source, never a deploy target.
    uint256 internal constant BASE_CHAIN_ID = 8453;
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            USDC                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // https://basescan.org/address/0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913
    address internal constant USDC_BASE = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    // https://sepolia.basescan.org/address/0x036CbD53842c5426634e7929541eC2318f3dCF7e
    address internal constant USDC_BASE_SEPOLIA = 0x036CbD53842c5426634e7929541eC2318f3dCF7e;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            sUSDS                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    // Sky's savings USDS, the first admitted AYC (#42). Its shape differs by
    // chain, which is why there are two adapters: on mainnet it is the savings
    // module itself, ERC-4626 over USDS, and prices its own shares.
    // https://etherscan.io/token/0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD
    address internal constant SUSDS_MAINNET = 0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD;

    // USDS, the vault's 18d underlying; the fork suite pins `asset()` to it.
    // https://etherscan.io/token/0xdC035D45d973E3EC169d2276DDab16f1e407384F
    address internal constant USDS_MAINNET = 0xdC035D45d973E3EC169d2276DDab16f1e407384F;

    // On Base it is a bridged ERC-20: `asset` and `convertToAssets` revert, so
    // the price comes from the SSR oracle below instead.
    // https://basescan.org/token/0x5875eEE11Cf8398102FdAd704C9E96607675467a
    address internal constant SUSDS_BASE = 0x5875eEE11Cf8398102FdAd704C9E96607675467a;

    // No Base Sepolia counterpart: Sky publishes none, so the sUSDS adapter is
    // fork-tested against Base and a testnet deployment binds a mock instead.

    // Spark's cross-chain SSR oracle. On Base, sUSDS is a bridged ERC-20 with
    // no vault surface - `asset` and `convertToAssets` revert - so the price per
    // share comes from here instead, synced over the canonical bridge.
    // https://basescan.org/address/0x65d946e533748A998B1f0E430803e39A6388f7a1
    address internal constant SSR_ORACLE_BASE = 0x65d946e533748A998B1f0E430803e39A6388f7a1;
}
