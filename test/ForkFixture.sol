// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "src/Addresses.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @notice Pinned Base mainnet fork plus funded actors. Every POC test that needs a fork
/// inherits this - 49 of the suite's 55. The exception is `test/Tokens.t.sol`, which is
/// plain `Test` over FT and RT and selects no fork.
/// @dev The block is pinned so a rerun is reproducible: the Chainlink answer and the
/// sUSDS price are both block-dependent.
/// @dev Deliberate departure from the documented `vm.envOr`-and-skip fork pattern
/// (foundry.toml's `[rpc_endpoints]` comment): there, fork tests are a subset of the
/// suite, so skipping when the RPC is unset still leaves a meaningful green run.
/// Here every test that inherits this fixture forks - skipping would let almost the
/// whole suite report green while asserting nothing, and a misconfigured CI run would
/// read as success. Failing loudly on an unset `RPC_BASE` is correct for this fixture
/// specifically.
abstract contract ForkFixture is Test {
    /// @dev Iterations one `_deployHookFor` call may spend before giving up. Ten times the
    /// 2^14 expected cost of a single match, so an honest mine never reaches it and a search
    /// that has genuinely gone wrong still terminates.
    uint256 internal constant HOOK_MINE_LIMIT = 163_840;

    /// @dev Canon's `RR^max` (`core-maths.md:419`) for every core the suite constructs, WAD:
    /// the reserve-ratio cap `convertExcessHeadroom` (P5) harvests above. Canon fixes no
    /// value for it — it is a Curator parameter inside deploy-time bounds (Definition 6) —
    /// so this is a fixture choice, not a protocol constant.
    /// @dev A GENESIS AT `zeta = 0.5` OPENS ABOVE IT, DELIBERATELY. Definition 10 gives
    /// `S_U = Delta^gen_U` against `S_R = (1-zeta)Delta^gen_U`, so `RR = 1/(1-zeta) = 2`
    /// at every genesis in this suite — above 1.5, which means P5 has real excess to harvest
    /// from any suite's fixture rather than needing a state built for it. `Headroom.t.sol`
    /// deploys its own core at `RR^max = 2` where it needs the at-the-cap boundary instead.
    uint256 internal constant RR_MAX = 1.5e18;

    /// @dev Canon's fee rate `gamma` (`core-maths.md:107`) for every currency the suite
    /// registers, WAD — and it is ZERO, so every figure asserted outside `Fees.t.sol` is a
    /// fee-free one: `S_U` still rises by the whole `Delta^in_U`, and `Q_U`/`B_U` stay empty.
    /// @dev A FIXTURE DEFAULT, NOT A PROTOCOL CONSTANT. Canon fixes no value for `gamma` any
    /// more than it does for `RR^max`; zero is chosen here so the suites written before the fee
    /// existed keep measuring exactly what they measured, and `Fees.t.sol` names its own rate
    /// per currency rather than moving this one.
    uint256 internal constant GAMMA = 0;

    /// @dev Canon's `alpha` share in bps, `alpha + beta = 1` (`:107`). Inert at `GAMMA = 0` —
    /// there is no fee to split — and named rather than inlined so the literal in every fixture
    /// reads as the parameter it is. `Fees.t.sol` is where the split is actually exercised.
    uint256 internal constant ALPHA_BPS = 10_000;

    address internal issuer = makeAddr("issuer");
    address internal lp = makeAddr("lp");

    /// @dev Where the next hook mine resumes. See `_deployHookFor` for why it is not reset.
    uint256 internal hookSalt;

    function setUp() public virtual {
        vm.createSelectFork(vm.envString("RPC_BASE"), Addresses.FORK_BLOCK);
    }

    /// @dev `deal` writes the balance slot directly; the `true` flag also adjusts
    /// totalSupply, which keeps a token's own invariants intact.
    function fundUSDC(address to, uint256 amount) internal {
        deal(Addresses.USDC, to, amount, true);
    }

    function fundCNGN(address to, uint256 amount) internal {
        deal(Addresses.CNGN, to, amount, true);
    }

    /// @dev One mined hook for one pool. A v4 hook's permissions ARE the bottom 14 bits of its
    /// address (D28), so it can only be deployed at a CREATE2 salt found by search -- and
    /// since `BaseCustomCurve` binds a single `PoolKey` one-shot, every currency needs its own.
    /// Lifted here rather than repeated in the ten suites that need it: the constructor args
    /// handed to the miner MUST be the ones deployed with or the mined address does not match,
    /// and that is exactly the line worth having in one place.
    /// @dev `A^ss` is part of the initcode the miner hashes, so two currencies with different
    /// amplifications search different address streams.
    /// @dev It does NOT call `HookMiner.find`, and that is a measured decision rather than a
    /// preference. `find` restarts at salt 0 on every call (`HookMiner.sol:32`) and skips a
    /// match that already carries code (`:36`), so mining the k-th hook of the SAME `A` rescans
    /// the k-1 salts it already used. One bit in 2^14 matches, so the k-th mine costs ~k*16384
    /// iterations and a test's total is quadratic -- and `MAX_LOOP` is 160_444 (`:14`), which is
    /// a HARD WALL at k = 9. `Genesis.t.sol`'s ordering probe constructs up to 16 currencies at
    /// one `A` in a single test, so `find` does not merely get slow there, it reverts
    /// "HookMiner: could not find salt". Resuming from where the last mine stopped makes the
    /// cost linear and removes the wall; the salt is still `HookMiner.computeAddress`'s, and the
    /// `assertEq` below is what proves the address really was mined rather than assumed.
    function _deployHookFor(uint256 a) internal returns (SSAMMHook fresh) {
        bytes memory initcode = abi.encodePacked(type(SSAMMHook).creationCode, abi.encode(Addresses.POOL_MANAGER, a));
        uint160 flags = _ssammHookFlags();
        for (uint256 i = 0; i < HOOK_MINE_LIMIT; i++) {
            address candidate = HookMiner.computeAddress(address(this), hookSalt, initcode);
            uint256 salt = hookSalt++;
            if (uint160(candidate) & Hooks.ALL_HOOK_MASK == flags && candidate.code.length == 0) {
                fresh = new SSAMMHook{salt: bytes32(salt)}(IPoolManager(Addresses.POOL_MANAGER), a);
                assertEq(address(fresh), candidate, "the hook deployed at the mined salt");
                return fresh;
            }
        }
        revert("no hook salt in HOOK_MINE_LIMIT");
    }

    /// @dev The five bits `BaseCustomCurve` declares (`BaseCustomCurve.sol:293-310`), restated
    /// here rather than read off `ViFiFactory.SSAMM_HOOK_FLAGS`: a fixture that asked the
    /// contract under test for the constant it is being checked against would agree with it
    /// however wrong it was.
    function _ssammHookFlags() internal pure returns (uint160) {
        return uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
    }
}
