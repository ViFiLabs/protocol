// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

/*
__      ___  __ _ _  __
\ \    / (_)/ _(_) |/ /
 \ \  / / _| |_ _| ' / ___  ___ _ __   ___ _ __
  \ \/ / | |  _| |  < / _ \/ _ \ '_ \ / _ \ '__|
   \  /  | | | | | . \  __/  __/ |_) |  __/ |
    \/   |_|_| |_|_|\_\___|\___| .__/ \___|_|
                               | |
                               |_|
*/

/// @notice The one contract that opens PoolManager locks for ViFi's non-swap work: genesis,
/// depth, realization and termination. Each entry opens one lock and makes one call inside it,
/// so MetaVifi and the hooks never unlock (D104). Swaps are opened by the router.
/// @dev IT HOLDS NO FUNDS AND NO STATE. The core settles its own PoolManager deltas inside the
/// lock this contract opens, so nothing passes through here but calldata and return values.
/// @dev THE CORE ADMITS IT BY ADDRESS, NOT BY A ROLE (D112, amended 2026-09-28).
/// `MetaVifi.setKeeper` binds this contract once, and the core's six keeper doors and the
/// factory's `createCurrency` admit that address alone, so no Admin lever can block them or open
/// them to anyone else. This contract holds no role. `VifiGovernance.bindKeeper` maps its own
/// gated entries to the roles the core used before: `createCurrency` the Curator's,
/// `addDepth`/`removeDepth` the Allocator's.
contract VifiKeeper is IUnlockCallback {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Structs Definitions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Which call `unlockCallback` makes inside the lock. Append-only: an ordinal is
    /// never reused or reordered (AGENTS.md section 12).
    enum Op {
        CreateCurrency,
        AddDepth,
        RemoveDepth,
        RealizeForLoss,
        DeclareTermination,
        EnforceTermination,
        MarkYield
    }

    /// @notice `unlockCallback` was called by something other than the PoolManager.
    error NotPoolManager();
    /// @notice `VifiGovernance` does not admit `caller` at `selector` right now.
    error NotAuthorized(address caller, bytes4 selector);
    /// @notice `declareTermination` was called by an address that is not a Curator.
    error NotCurator(address caller);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     State variables                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    IPoolManager public immutable poolManager;
    MetaVifi public immutable metaVifi;
    ViFiFactory public immutable factory;
    address internal immutable i_governance;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Modifiers Definition                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    constructor(address _governance, IPoolManager _poolManager, MetaVifi _metaVifi, ViFiFactory _factory) {
        i_governance = _governance;
        poolManager = _poolManager;
        metaVifi = _metaVifi;
        factory = _factory;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Canon's admission: registers a currency through the factory inside one lock, so the
    /// core can mint its vpAMM position directly. Curator-gated.
    function createCurrency(ViFiFactory.CurrencyParams calldata p) external onlyGovernance returns (bytes32 id) {
        id = abi.decode(_run(Op.CreateCurrency, abi.encode(p)), (bytes32));
    }

    /// @notice Canon's P7 (`MetaVifi.addDepth`) inside one lock. Allocator-gated.
    function addDepth(bytes32 id, uint256 usdcFromHub)
        external
        onlyGovernance
        returns (uint256 rPooled, uint256 fPooled)
    {
        (rPooled, fPooled) = abi.decode(_run(Op.AddDepth, abi.encode(id, usdcFromHub)), (uint256, uint256));
    }

    /// @notice Canon's P8 (`MetaVifi.removeDepth`) inside one lock. Allocator-gated.
    function removeDepth(bytes32 id, uint256 rOut)
        external
        onlyGovernance
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        (rExercised, usdcToHub) = abi.decode(_run(Op.RemoveDepth, abi.encode(id, rOut)), (uint256, uint256));
    }

    /// @notice Canon's stage 3a (`MetaVifi.realizeForLoss`) inside a fresh lock. Permissionless.
    /// @dev The core admits it only from this contract, for `markYield`'s reason (D114).
    function realizeForLoss() external returns (uint256 realized, uint256 unmet) {
        (realized, unmet) = abi.decode(_run(Op.RealizeForLoss, ""), (uint256, uint256));
    }

    /// @notice `MetaVifi.markYield` inside a fresh lock. Permissionless.
    /// @dev An escalating mark runs the raise (#180), which unwinds depth and prices the collateral
    /// door off live reserves, so the core admits it only from this contract and this entry opens
    /// a fresh lock for it: nothing can move the vpAMM ahead of the reads in the same lock (D114).
    function markYield() external returns (uint256 y) {
        y = abi.decode(_run(Op.MarkYield, ""), (uint256));
    }

    /// @notice The governance door (D113): the Curator closes a currency the Guardian has
    /// co-signed. The core requires this contract and the co-sign; this entry requires the Curator
    /// and names them, so the chain still shows which two roles acted (D74).
    /// @dev `isCurator` RATHER THAN `canCall`, the core's old reason: canon does not put
    /// termination in the timelocked set, so the Curator's execution delay does not apply.
    function declareTermination(bytes32 id) external returns (uint256 vaultTake) {
        if (!IVifiGovernance(i_governance).isCurator(msg.sender)) revert NotCurator(msg.sender);
        emit IMetaVifi.TerminationDeclared(id, msg.sender);
        vaultTake = abi.decode(_run(Op.DeclareTermination, abi.encode(id)), (uint256));
    }

    /// @notice The rule door (D114), permissionless. It opens a FRESH lock for the one call, and
    /// `PoolManager.unlock` refuses to open inside another lock, so nothing can swap the vpAMM
    /// ahead of the theta read in the same lock (#189).
    function enforceTermination(bytes32 id) external returns (MetaVifi.ThetaOutcome outcome, uint256 vaultTake) {
        (outcome, vaultTake) = abi.decode(_run(Op.EnforceTermination, abi.encode(id)), (MetaVifi.ThetaOutcome, uint256));
    }

    /// @notice The PoolManager's callback: makes the one call the entry asked for, inside the lock.
    /// @dev Only the PoolManager may call it, and it calls back only the address that called
    /// `unlock`, so the payload is always one this contract encoded.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (Op op, bytes memory args) = abi.decode(data, (Op, bytes));
        if (op == Op.CreateCurrency) {
            return abi.encode(factory.createCurrency(abi.decode(args, (ViFiFactory.CurrencyParams))));
        }
        if (op == Op.AddDepth) {
            (bytes32 id, uint256 usdcFromHub) = abi.decode(args, (bytes32, uint256));
            (uint256 rPooled, uint256 fPooled) = metaVifi.addDepth(id, usdcFromHub);
            return abi.encode(rPooled, fPooled);
        }
        if (op == Op.RemoveDepth) {
            (bytes32 id, uint256 rOut) = abi.decode(args, (bytes32, uint256));
            (uint256 rExercised, uint256 usdcToHub) = metaVifi.removeDepth(id, rOut);
            return abi.encode(rExercised, usdcToHub);
        }
        if (op == Op.RealizeForLoss) {
            (uint256 realized, uint256 unmet) = metaVifi.realizeForLoss();
            return abi.encode(realized, unmet);
        }
        if (op == Op.MarkYield) return abi.encode(metaVifi.markYield());
        if (op == Op.DeclareTermination) return abi.encode(metaVifi.declareTermination(abi.decode(args, (bytes32))));
        (MetaVifi.ThetaOutcome outcome, uint256 vaultTake) = metaVifi.enforceTermination(abi.decode(args, (bytes32)));
        return abi.encode(outcome, vaultTake);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Internal functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _run(Op op, bytes memory args) internal returns (bytes memory) {
        return poolManager.unlock(abi.encode(op, args));
    }

    /// @dev `MetaVifi._onlyGovernance`'s gate: one `canCall`, `immediate` required, so a scheduled
    /// call through `VifiGovernance.execute` passes too.
    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert NotAuthorized(msg.sender, msg.sig);
    }
}
