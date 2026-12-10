// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";

// The governance scene's harness. The constructor passes its inputs through and records them with its block time: the
// contract keeps them only inside AccessManager's private records, and a check at deployment must name them. A
// member's record, one field per view. The selectors the binders map, one view each, by the binder's own expression:
// the core, the keeper and the vault are not in the scene, so a rule cannot name their selectors otherwise. The
// operation id of a binder's call. Nothing else.
contract VifiGovernanceHarness is VifiGovernance {
    Appointment internal deployedAppointment;
    Delays internal deployedDelays;
    uint256 internal deployedTime;

    constructor(Appointment memory a, Delays memory d, uint32 executionWindow_) VifiGovernance(a, d, executionWindow_) {
        deployedAppointment = a;
        deployedDelays = d;
        deployedTime = block.timestamp;
    }

    // The deployment's inputs.
    function deployedAdmin() external view returns (address) {
        return deployedAppointment.admin;
    }

    function deployedOwner() external view returns (address) {
        return deployedAppointment.owner;
    }

    function deployedCurator() external view returns (address) {
        return deployedAppointment.curator;
    }

    function deployedAllocator() external view returns (address) {
        return deployedAppointment.allocator;
    }

    function deployedGuardian() external view returns (address) {
        return deployedAppointment.guardian;
    }

    function deployedCuratorDelay() external view returns (uint32) {
        return deployedDelays.curator;
    }

    function deployedGrantDelay() external view returns (uint32) {
        return deployedDelays.grant;
    }

    function deployedAt() external view returns (uint256) {
        return deployedTime;
    }

    // A member's record as AccessManager's getAccess answers it, one field each: a check at deployment reads them in
    // an expression, where the getter's tuple cannot be taken apart.
    function memberSince(uint64 roleId, address account) external view returns (uint48) {
        (uint48 since,,,) = getAccess(roleId, account);
        return since;
    }

    function executionDelayOf(uint64 roleId, address account) external view returns (uint32) {
        (, uint32 currentDelay,,) = getAccess(roleId, account);
        return currentDelay;
    }

    // The id AccessManager schedules a binder's call under, by its own hashOperation over the call's data: a rule
    // names the operation its binder call would consume, which CVL cannot encode.
    function binderOperation(address caller, bytes4 selector, address target) external view returns (bytes32) {
        return this.hashOperation(caller, address(this), abi.encodeWithSelector(selector, target));
    }

    // The core's table (bindMetaVifi).
    function selMvSetVault() external pure returns (bytes4) {
        return MetaVifi.setVault.selector;
    }

    function selMvSetFactory() external pure returns (bytes4) {
        return MetaVifi.setFactory.selector;
    }

    function selMvSetKeeper() external pure returns (bytes4) {
        return MetaVifi.setKeeper.selector;
    }

    function selMvCollectManagerFee() external pure returns (bytes4) {
        return MetaVifi.collectManagerFee.selector;
    }

    function selMvListAdapter() external pure returns (bytes4) {
        return MetaVifi.listAdapter.selector;
    }

    function selMvDelistAdapter() external pure returns (bytes4) {
        return MetaVifi.delistAdapter.selector;
    }

    function selMvSetOtcFloors() external pure returns (bytes4) {
        return MetaVifi.setOtcFloors.selector;
    }

    function selMvStepAdapterCap() external pure returns (bytes4) {
        return MetaVifi.stepAdapterCap.selector;
    }

    function selMvPushToHub() external pure returns (bytes4) {
        return MetaVifi.pushToHub.selector;
    }

    function selMvPullFromHub() external pure returns (bytes4) {
        return MetaVifi.pullFromHub.selector;
    }

    function selMvDeployIdle() external pure returns (bytes4) {
        return IAYCRegistry.deployIdle.selector;
    }

    function selMvDeployHubToHeadroom() external pure returns (bytes4) {
        return MetaVifi.deployHubToHeadroom.selector;
    }

    function selMvSetOtcPremiumLimit() external pure returns (bytes4) {
        return MetaVifi.setOtcPremiumLimit.selector;
    }

    function selMvPause() external pure returns (bytes4) {
        return MetaVifi.pause.selector;
    }

    function selMvCosignTermination() external pure returns (bytes4) {
        return MetaVifi.cosignTermination.selector;
    }

    // The keeper's table (bindKeeper).
    function selVkCreateCurrency() external pure returns (bytes4) {
        return VifiKeeper.createCurrency.selector;
    }

    function selVkAddDepth() external pure returns (bytes4) {
        return VifiKeeper.addDepth.selector;
    }

    function selVkRemoveDepth() external pure returns (bytes4) {
        return VifiKeeper.removeDepth.selector;
    }

    // The vault's table (bindVault).
    function selVuSetFees() external pure returns (bytes4) {
        return VifiUSDC.setFees.selector;
    }

    function selVuSetEpochTiming() external pure returns (bytes4) {
        return VifiUSDC.setEpochTiming.selector;
    }
}
