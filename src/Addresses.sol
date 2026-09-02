// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Rented Base mainnet addresses. Each carries the evidence that identified it;
/// evidence is the contract's own answer to a call, never documentation.
library Addresses {
    // symbol()="USDC", decimals()=6
    address internal constant USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    // symbol()="cNGN", decimals()=6
    address internal constant CNGN = 0x46C85152bFe9f96829aA94755D9f915F9B10EF5F;
    // symbol()="USDS"
    address internal constant USDS = 0x820C137fa70C8691f0e44Dc420a5e53c168921Dc;
    // symbol()="sUSDS", decimals()=18
    address internal constant SUSDS = 0x5875eEE11Cf8398102FdAd704C9E96607675467a;
    // usdc()/usds()/susds() return the three above
    address internal constant PSM3 = 0x1601843c5E9bC251A3272907010AFa41Fa18347E;
    // 24,010 bytes; owner() answers
    address internal constant POOL_MANAGER = 0x498581fF718922c3f8e6A244956aF099B2652b2b;
    // name()="Uniswap v4 Positions NFT"; poolManager() == POOL_MANAGER
    // Asserted, never called. NOT "never will be": that read of D9 is superseded by
    // DESIGN-custody.md D21, which routes the vpAMM position through this contract in M2b
    // while `MetaVifi` still holds it. Today the core mints its own full-range position
    // through unlock/modifyLiquidity and nothing here is called, so this is a forward
    // dependency rather than a decoy -- and the assertion is what proves the fork is the
    // Base v4 deployment we mean either way.
    address internal constant POSITION_MANAGER = 0x7C5f5A4bBd8fD63184577525326123B519429bDc;
    // name()="Yearn v3.0.4 Vault Factory"
    address internal constant YEARN_FACTORY = 0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F;
    // description()="NGN / USD", decimals()=8
    address internal constant NGN_USD_FEED = 0xdfbb5Cbc88E382de007bfe6CE99C388176ED80aD;

    // The canonical deterministic-deployment proxy, byte-identical on every chain that has
    // it: 69 bytes of runtime that CREATE2s `calldata[32:]` under `calldata[:32]` as the salt
    // and returns the deployed address. What `forge script` uses for `new X{salt: ...}`, and
    // therefore what `msg.sender` is inside a mined hook's constructor (D28). Pinned by its
    // exact runtime bytecode in `test/Addresses.t.sol`, not by name.
    address internal constant CREATE2_PROXY = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    uint256 internal constant FORK_BLOCK = 50753601;
}
