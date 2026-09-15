// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Rented addresses, keyed by the chain the deploy runs on. Each carries the evidence
/// that identified it; evidence is the contract's own answer to a call, never documentation.
/// @dev THE TABLE COVERS TWO CHAINS AND THE VIEWS BELOW ARE HOW A CALLER PICKS. A plain
/// constant cannot switch on `block.chainid`, so anything that must work on both chains reads
/// through `usdc()`, `poolManager()` or `positionManager()`, which resolve against `BASE` and
/// `BASE_SEPOLIA` and REFUSE every other chain. The bare constants stay for the code and tests
/// whose domain is already one chain, and the mainnet names keep their historical spelling.
/// @dev WHAT THE SEPOLIA ROWS ARE AND ARE NOT, per `docs/sepolia-recon.md`: the v4 pair, USDC
/// and the Yearn pair are rented on both chains; USDS, sUSDS, PSM3, the Morpho vault and the
/// NGN/USD feed exist on MAINNET ONLY, so their constants must not be consumed on 84532. The
/// per-currency rows get a mock there (slice 2 of the testnet deployment), not these values.
library Addresses {
    /// @notice The two chains this table covers. Every view below resolves against exactly
    /// these; anything else reverts `UnsupportedChain` rather than being served a Base address
    /// that holds no code on the target chain.
    uint256 internal constant BASE = 8453;
    uint256 internal constant BASE_SEPOLIA = 84532;

    /// @dev Raised by the chain-resolved views for a chain with no row. A revert rather than a
    /// zero: a silent zero would deploy clean and then revert on a user's first call, which is
    /// the failure mode `Deploy.checkRentedInfra` exists to make a refusal.
    error UnsupportedChain(uint256 chainId);

    // ======================================= Base mainnet (8453) =======================================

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
    // name()="Steakhouse Prime USDC", symbol()="steakUSDC", asset()==USDC. A Morpho Vaults V2
    // vault on Base, holding 448,532,188 USDC at FORK_BLOCK.
    // CHOSEN OVER SKY'S PSM3 ON DEPTH, measured rather than assumed. PSM3 is a peg module and
    // not a curve, so its capacity is bare inventory: it can absorb 1,072,325 USDC (its sUSDS
    // balance) and return 996,522 (its USDC balance). Deploying 1.8M into it reverts
    // `SUsds/insufficient-balance`. This vault takes 1.8M and returns it for 1 raw unit.
    // SKY-DIRECT WAS EVALUATED AND DOES NOT EXIST ON BASE: sUSDS here is a BRIDGED ERC-20 --
    // `asset()`, `deposit()`, `mint()` and `convertToShares()` all revert -- so USDS cannot be
    // staked into it locally, and every route to sUSDS on Base is bounded by somebody's
    // existing inventory.
    // CAVEAT, MEASURED: this is Vaults V2, and its `maxWithdraw`/`maxRedeem` return 0 while
    // `withdraw` succeeds -- `previewRedeem` and `convertToAssets` are correct. So the venue's
    // liquidity bound is UNOBSERVABLE here; see `ERC4626Adapter.withdrawableNow`.
    address internal constant MORPHO_PRIME_USDC = 0xbeef0e0834849aCC03f0089F01f4F1Eeb06873C9;
    // 24,010 bytes; owner() answers
    address internal constant POOL_MANAGER = 0x498581fF718922c3f8e6A244956aF099B2652b2b;
    // name()="Uniswap v4 Positions NFT"; poolManager() == POOL_MANAGER
    // Asserted AND called: `MetaVifi._mintVpamm` mints the vpAMM position through this
    // contract rather than opening one directly on the PoolManager, and holds the resulting
    // ERC-721 itself. The assertion also proves the fork is the Base v4 deployment we mean.
    address internal constant POSITION_MANAGER = 0x7C5f5A4bBd8fD63184577525326123B519429bDc;
    // name()="Yearn v3.0.4 Vault Factory"
    address internal constant YEARN_FACTORY = 0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F;
    // apiVersion()="3.0.4"; FACTORY() == YEARN_FACTORY. The TokenizedStrategy singleton every
    // strategy built on Yearn's `BaseStrategy` delegatecalls: `BaseStrategy` carries no logic
    // of its own, so this address IS the strategy's implementation. It is not ours to deploy
    // -- Yearn deployed and maintains it -- and `lib/tokenized-strategy` is pinned to the
    // v3.0.4 TAG precisely because that tag's `BaseStrategy` hardcodes this address. Yearn's
    // master branch instead carries a Foundry TEST placeholder
    // (0x2e234DAe75C793f67A35089C9d99245E1C58470b, which holds no code on Base), so a pin to a
    // branch commit rather than a release tag builds a strategy whose every delegatecall
    // silently no-ops. `FloatStrategy.t.sol` asserts the deployed strategy's own constant
    // against this one, which is what makes that regression fail loudly.
    address internal constant YEARN_TOKENIZED_STRATEGY = 0xD377919FA87120584B21279a491F82D5265A139c;
    // description()="NGN / USD", decimals()=8
    address internal constant NGN_USD_FEED = 0xdfbb5Cbc88E382de007bfe6CE99C388176ED80aD;

    // The canonical deterministic-deployment proxy, byte-identical on every chain that has
    // it: 69 bytes of runtime that CREATE2s `calldata[32:]` under `calldata[:32]` as the salt
    // and returns the deployed address. What `forge script` uses for `new X{salt: ...}`, and
    // therefore what `msg.sender` is inside a mined hook's constructor. Pinned by its
    // exact runtime bytecode in `test/Addresses.t.sol`, not by name.
    address internal constant CREATE2_PROXY = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    // ======================================= Base Sepolia (84532) =======================================

    // symbol()="USDC", decimals()=6, 1,798 bytes. Balances come from Circle's faucet.
    // https://sepolia.basescan.org/address/0x036CbD53842c5426634e7929541eC2318f3dCF7e
    address internal constant USDC_BASE_SEPOLIA = 0x036CbD53842c5426634e7929541eC2318f3dCF7e;
    // 24,009 bytes; owner() answers. The v4 deployment `POSITION_MANAGER_BASE_SEPOLIA` binds.
    // https://sepolia.basescan.org/address/0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408
    address internal constant POOL_MANAGER_BASE_SEPOLIA = 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408;
    // 23,877 bytes; name()="Uniswap v4 Positions NFT", symbol()="UNI-V4-POSM",
    // poolManager() == POOL_MANAGER_BASE_SEPOLIA, permit2() == 0x000000000022D473030F116dDEE9F6B43aC78BA3.
    // https://sepolia.basescan.org/address/0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80
    address internal constant POSITION_MANAGER_BASE_SEPOLIA = 0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80;

    // ======================================= Chain-resolved views =======================================

    /// @notice The escrow asset on the running chain, USDC on both covered chains.
    function usdc() internal view returns (address) {
        if (block.chainid == BASE) return USDC;
        if (block.chainid == BASE_SEPOLIA) return USDC_BASE_SEPOLIA;
        revert UnsupportedChain(block.chainid);
    }

    /// @notice The Uniswap v4 `PoolManager` on the running chain.
    function poolManager() internal view returns (address) {
        if (block.chainid == BASE) return POOL_MANAGER;
        if (block.chainid == BASE_SEPOLIA) return POOL_MANAGER_BASE_SEPOLIA;
        revert UnsupportedChain(block.chainid);
    }

    /// @notice The Uniswap v4 `PositionManager` on the running chain.
    function positionManager() internal view returns (address) {
        if (block.chainid == BASE) return POSITION_MANAGER;
        if (block.chainid == BASE_SEPOLIA) return POSITION_MANAGER_BASE_SEPOLIA;
        revert UnsupportedChain(block.chainid);
    }

    uint256 internal constant FORK_BLOCK = 50753601;
}
