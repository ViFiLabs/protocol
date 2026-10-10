// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Rented addresses, keyed by chain. Evidence is each contract's own answer to a call.
/// @dev USDS, sUSDS, PSM3, and the Morpho vault are Base mainnet only
/// (`docs/sepolia-recon.md`). A constant cannot switch on `block.chainid`, so anything that
/// must work on both chains reads the views below.
library Addresses {
    uint256 internal constant BASE = 8453;
    uint256 internal constant BASE_SEPOLIA = 84532;
    uint256 internal constant ARC_TESTNET = 5042002;

    /// @dev Refused by every view for a chain with no row, rather than served a Base address
    /// that holds no code there.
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
    // Uniswap's stock Universal Router; poolManager() == POOL_MANAGER. Swaps open their lock
    // here (D104): `test/UniversalRouter.t.sol` walks USDC to cNGN and back through it.
    // https://basescan.org/address/0x6fF5693b99212Da76ad316178A184AB56D299b43
    address internal constant UNIVERSAL_ROUTER = 0x6fF5693b99212Da76ad316178A184AB56D299b43;
    // Uniswap's stock V4Quoter; poolManager() == POOL_MANAGER.
    // https://basescan.org/address/0x0d5e0f971ed27fbff6c2837bf31316121532048d
    address internal constant V4_QUOTER = 0x0d5e0F971ED27FBfF6c2837bf31316121532048D;
    // Uniswap's canonical Permit2, the same address on every chain. The Universal Router pulls a
    // swapper's input through it.
    // https://basescan.org/address/0x000000000022D473030F116dDEE9F6B43aC78BA3
    address internal constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;
    // The canonical deterministic-deployment proxy, byte-identical on every chain that has
    // it: 69 bytes of runtime that CREATE2s `calldata[32:]` under `calldata[:32]` as the salt
    // and returns the deployed address. What `forge script` uses for `new X{salt: ...}`, and
    // therefore what `msg.sender` is inside a mined hook's constructor. Pinned by its
    // exact runtime bytecode in `test/Addresses.t.sol`, not by name.
    address internal constant CREATE2_PROXY = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    // Reclaim's official verifier, an ERC1967 proxy Reclaim can upgrade. `OracleZk` checks
    // proofs against it, so it is a trust anchor fixed per currency at registration.
    // https://basescan.org/address/0x8CDc031d5B7F148ab0435028B16c682c469CEfC3
    address internal constant RECLAIM_VERIFIER = 0x8CDc031d5B7F148ab0435028B16c682c469CEfC3;

    // ======================================= Base Sepolia (84532) =======================================

    // symbol()="USDC", decimals()=6. Balances come from Circle's faucet.
    // https://sepolia.basescan.org/address/0x036CbD53842c5426634e7929541eC2318f3dCF7e
    address internal constant USDC_BASE_SEPOLIA = 0x036CbD53842c5426634e7929541eC2318f3dCF7e;
    // 24,009 bytes; owner() answers.
    // https://sepolia.basescan.org/address/0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408
    address internal constant POOL_MANAGER_BASE_SEPOLIA = 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408;
    // Reclaim's official verifier on Base Sepolia.
    // https://sepolia.basescan.org/address/0xF90085f5Fd1a3bEb8678623409b3811eCeC5f6A5
    address internal constant RECLAIM_VERIFIER_BASE_SEPOLIA = 0xF90085f5Fd1a3bEb8678623409b3811eCeC5f6A5;

    // ======================================= Arc testnet (5042002) =======================================

    // Uniswap's official v4 PoolManager on Arc, 24,009 bytes like Base's. owner() answers. Uniswap
    // lists it for Arc at https://developers.uniswap.org/contracts/v4/deployments, and the testnet
    // RPC serves the same code.
    // https://testnet.arcscan.app/address/0x8366a39CC670B4001A1121B8F6A443A643e40951
    address internal constant POOL_MANAGER_ARC_TESTNET = 0x8366a39CC670B4001A1121B8F6A443A643e40951;
    // Uniswap's stock Universal Router on Arc; poolManager() == POOL_MANAGER_ARC_TESTNET. It decodes
    // the 5-field `ExactInputParams` with `minHopPriceX36`; Base's router decodes the 4-field one.
    address internal constant UNIVERSAL_ROUTER_ARC_TESTNET = 0x4fcA4a51Ab4F23A7447b3284fBd7D73289A89Fb1;
    // Uniswap's stock V4Quoter on Arc; poolManager() == POOL_MANAGER_ARC_TESTNET.
    address internal constant V4_QUOTER_ARC_TESTNET = 0x8Dc178eFB8111BB0973Dd9d722ebeFF267c98F94;
    // Uniswap's stock StateView on Arc; poolManager() == POOL_MANAGER_ARC_TESTNET.
    address internal constant STATE_VIEW_ARC_TESTNET = 0xF3334192D15450CdD385c8B70e03f9A6bD9E673b;
    // Reclaim has no verifier on Arc. This is the `MockReclaimVerifier` that step 0
    // (`prepare-sepolia-mocks`) deploys, at the address recorded here.
    address internal constant RECLAIM_VERIFIER_ARC_TESTNET = 0x0e016E72bc629e757E0241D33f9e07B089FDaAac;

    // ======================================= Chain-resolved views =======================================

    /// @notice True on Base mainnet, false on Base Sepolia and Arc testnet. Any other chain is refused. The one
    /// chain gate: the views below and the scripts' per-chain resolvers both reach it.
    function isMainnet() internal view returns (bool) {
        if (block.chainid == BASE) return true;
        if (block.chainid == BASE_SEPOLIA || block.chainid == ARC_TESTNET) return false;
        revert UnsupportedChain(block.chainid);
    }

    /// @dev Arc testnet has no mapped USDC: its escrow asset is the step 0 `MockUSDC`.
    function usdc() internal view returns (address) {
        if (block.chainid == ARC_TESTNET) revert UnsupportedChain(block.chainid);
        return isMainnet() ? USDC : USDC_BASE_SEPOLIA;
    }

    function poolManager() internal view returns (address) {
        if (block.chainid == ARC_TESTNET) return POOL_MANAGER_ARC_TESTNET;
        return isMainnet() ? POOL_MANAGER : POOL_MANAGER_BASE_SEPOLIA;
    }

    function reclaimVerifier() internal view returns (address) {
        if (block.chainid == ARC_TESTNET) return RECLAIM_VERIFIER_ARC_TESTNET;
        return isMainnet() ? RECLAIM_VERIFIER : RECLAIM_VERIFIER_BASE_SEPOLIA;
    }

    uint256 internal constant FORK_BLOCK = 50753601;
}
