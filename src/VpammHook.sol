// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/src/types/BeforeSwapDelta.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";

/// @notice The one read this hook makes back into the core.
/// @dev DELIBERATELY NOT `IMetaVifi`. The hook needs exactly one answer from the core and
/// binding the whole interface would make the two contracts mutually dependent for nothing.
interface IVpammSwapAuthority {
    function vpammSwapAuthorized(PoolId id) external view returns (bool);
}

/// @notice The door on every vpAMM: swaps run only inside a window the core itself opened.
/// @dev THE SURFACE THIS CLOSES. `MetaVifi.rho(id)` reads live `slot0` off a pool opened with
/// `hooks: IHooks(address(0))`, so any outsider could move every mark that depends on it --
/// `dMark`, `navLP`, `navL`, `liquidCapacity`, and since #204 the buffer floor as well -- by
/// swapping the pool and swapping back. The contracts recorded this twice as "KNOWN
/// MANIPULATION SURFACE, RECORDED RATHER THAN FIXED" and named the fix as "a role gate on this
/// entrypoint ... or a vpAMM hook -- a decision above this contract". The decision is made: the
/// vpAMM is not meant to be permissionlessly tradeable, so the door refuses rather than detects.
/// @dev IT GATES ON THE CORE'S TRANSIENT AUTHORIZATION AND NEVER ON `sender`, AND THAT IS THE
/// WHOLE SECURITY ARGUMENT. `ViFiRouter` is a PERMISSIONLESS contract and carries no trust: it
/// is the address v4 reports as the unlocker, so a `sender == router` check would authorize
/// anyone who can get the router to swap, which is the property we are trying to remove rather
/// than the one we want. The flag is `MetaVifi`'s, keyed by `PoolId`, and set only around the
/// core's own two vpAMM legs. Authorization therefore travels with the CALL the core made, not
/// with the identity of whoever happens to be holding v4's lock -- and it stays correct if the
/// router is replaced, re-gated, or opened up further.
/// @dev ONE HOOK SERVES EVERY vpAMM, unlike `SSAMMHook`. Nothing here is per-pool except the two
/// mappings, both keyed by `PoolId`, so a singleton costs one CREATE2 mine for the protocol
/// instead of one per currency. It also means `marksClean` can answer for a pool this hook has
/// never seen: an unknown `PoolId` is simply a pool that was never put behind the door.
/// @dev THE FLAGS ARE `BEFORE_SWAP` AND NOTHING ELSE, which is a measured choice and not a
/// minimal-surface reflex. No `BEFORE_SWAP_RETURNS_DELTA` and no dynamic fee, so the hook holds
/// zero economic authority over the pool -- it can refuse a swap and it can never reprice one.
/// The liquidity flags are absent because they are not needed: `CoreLib.priceFrame` reads depth
/// through `getPositionInfo(pid, positionManager, lower, upper, bytes32(c.tokenId))`, which is
/// scoped to the core's OWN position, so an outsider who adds liquidity to a vpAMM moves no
/// quantity `liquidCapacity`, `realizationShare` or `residualDepth` reads. Price is the only
/// pool-wide quantity the marks touch, and only a swap moves price.
/// @dev **Competing-`PoolKey` trust assumption, inherited from `SSAMMHook` and weaker here.**
/// `PoolManager.initialize` is permissionless, so anyone may stand up a rival pool over the same
/// two tokens naming a different hook or none. That rival is a separate object with separate
/// reserves; the residual risk lands on whoever resolves "the pool for this pair" by token
/// addresses rather than by the registered key. `MetaVifi.Currency.vpammKey` is the protocol's
/// defence: every first-party path swaps against the stored key. Unlike the single-pool
/// `SSAMMHook`, a rival key naming THIS hook is not refused at initialize -- the hook is a
/// singleton and binds nothing -- but such a pool is still not in the registry, so no mark reads
/// it and the door merely protects a pool nobody values against.
contract VpammHook is BaseHook {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Structs Definitions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The first price this hook saw for a pool in a given block.
    /// @dev BOTH FIELDS FIT ONE SLOT (`64 + 160 = 224`), so the stamp costs one warm `SSTORE`
    /// on the first swap of a block and nothing on the rest of it.
    struct Stamp {
        uint64 blockNumber;
        uint160 sqrtPriceX96;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Event Definitions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    error UnauthorizedVpammSwap(PoolId id, address unlocker);
    error ZeroAuthority();

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:°.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The core, the only contract that may open a swap window.
    IVpammSwapAuthority public immutable i_authority;

    /// @notice Per pool, the first price seen in the current block.
    /// @dev A DETECTOR INPUT RESERVED FOR A PIVOT, NEVER A VALUATION INPUT. Nothing marks,
    /// prices or settles off this number and nothing may start: it is written before the gate
    /// runs, so on a pool whose door is later removed it would be the attacker's own price.
    /// @dev IT IS CARRIED NOW BECAUSE ADDING IT LATER COSTS A MIGRATION. A hook's permissions
    /// live in its address bits, `PoolId` hashes the `PoolKey` and the key names the hook, so a
    /// hook with one more storage field is different initcode, a different mined address, a
    /// different key, and a second re-creation of every vpAMM with its position re-seeded. The
    /// field costs a slot; re-adding it costs the whole migration a second time.
    mapping(PoolId => Stamp) public stampOf;

    /// @notice Per pool, the block in which an UNPRIVILEGED caller last moved the price.
    /// @dev UNWRITABLE WHILE THE DOOR STANDS, AND THAT IS NOT AN OVERSIGHT. `_beforeSwap`
    /// reverts an unauthorized swap, and a revert unwinds any write made on the way to it, so
    /// while the door refuses this mapping can only ever hold zero. It exists for the same
    /// reason the stamp does -- the pivot in the issue's Out of scope replaces the refusal with
    /// a detector, and that change is one line here (`revert` becomes a write to this mapping)
    /// instead of a second migration.
    /// @dev IT IS WHY `marksClean` IS AN HONEST QUESTION TODAY AND NOT A CONSTANT. With the door
    /// up the answer turns entirely on whether a currency's pool is behind this hook at all,
    /// which is a real and per-currency fact: a vpAMM created before the hook, or missed at
    /// migration, has nothing in front of it and must answer false.
    mapping(PoolId => uint64) public movedAtBlock;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Initializer ( for VpammHook )              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `BaseHook`'s constructor calls `_validateHookAddress`, which reverts
    /// `HookAddressNotValid` unless this address really does encode `getHookPermissions`. The
    /// zero-authority check therefore fires only at an already-mined address, which is the
    /// right order: a mis-mined salt is the louder failure and should be the one reported.
    constructor(IPoolManager _poolManager, IVpammSwapAuthority _authority) BaseHook(_poolManager) {
        if (address(_authority) == address(0)) revert ZeroAuthority();
        i_authority = _authority;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `beforeSwap` alone. See the contract header for why the liquidity flags are absent
    /// rather than merely unused, and why no return-delta or dynamic-fee flag is set.
    function getHookPermissions() public pure override returns (Hooks.Permissions memory permissions) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterAddLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: false,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  User facing Getter functions               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Did an unprivileged caller move this pool's price in this block?
    /// @dev THE READ `MetaVifi.marksClean` COMPOSES WITH, and the reason that function asks this
    /// hook rather than computing anything itself: "has the price changed since the top of the
    /// block" is the wrong question. The core's OWN legs move the vpAMM by design -- an epoch's
    /// Tier-1 realizations, `removeDepth`, `terminate` -- and canon's Definition 12 requires
    /// `p_E` to be struck AFTER exactly those marks, so a bare price-change marker would gate
    /// fulfilment on the very corrections it exists to price against. Privileged and
    /// unprivileged movement are recorded separately for that reason, and only the second kind
    /// is ever an answer here.
    function movedThisBlock(PoolId id) external view returns (bool) {
        return movedAtBlock[id] == uint64(block.number);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev THE STAMP RUNS BEFORE THE GATE AND CANNOT REVERT, which is the ordering the issue
    /// specifies and it is load-bearing for the pivot rather than for today: a detector that
    /// stamped after its own check would never record the move it exists to notice.
    /// @dev THE GATE IS THE CORE'S TRANSIENT FLAG, KEYED BY THIS POOL. Keying it by `PoolId`
    /// rather than a bare boolean is what stops one authorized leg from carrying a second,
    /// unrelated pool's swap through the door inside the same transaction.
    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        PoolId id = key.toId();
        _stamp(id);
        if (!i_authority.vpammSwapAuthorized(id)) revert UnauthorizedVpammSwap(id, sender);
        return (BaseHook.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    /// @dev ONCE PER BLOCK PER POOL. A later swap in the same block must not overwrite the
    /// price the block opened at, or the stamp would track the attacker rather than the
    /// pre-attack state it is meant to preserve.
    function _stamp(PoolId id) private {
        Stamp storage s = stampOf[id];
        if (s.blockNumber == uint64(block.number)) return;
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(id);
        s.blockNumber = uint64(block.number);
        s.sqrtPriceX96 = sqrtPriceX96;
    }
}
