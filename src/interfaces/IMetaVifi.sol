// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IRent} from "src/interfaces/core/IRent.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {ICircuitBreaker} from "src/interfaces/core/ICircuitBreaker.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {ICustodian} from "src/interfaces/core/ICustodian.sol";
import {IGuarantor} from "src/interfaces/core/IGuarantor.sol";
import {IDepth} from "src/interfaces/core/IDepth.sol";
import {IAirlock} from "src/interfaces/core/IAirlock.sol";
import {IRegistry} from "src/interfaces/core/IRegistry.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {ILedgers} from "src/interfaces/core/ILedgers.sol";
import {IThetaSync} from "src/interfaces/core/IThetaSync.sol";
import {IManagerFees} from "src/interfaces/core/IManagerFees.sol";
import {IDeprecated} from "src/interfaces/core/IDeprecated.sol";

/// @notice Interface for the core, assembled from the slices in src/interfaces/core/
/// @dev Declares nothing of its own: every function and event lives in the slice that owns it
interface IMetaVifi is
    IRent,
    IVARQ,
    IOTCDesk,
    ICircuitBreaker,
    ITerminator,
    IRealizer,
    IAYCRegistry,
    ICustodian,
    IGuarantor,
    IDepth,
    IAirlock,
    IRegistry,
    IBindings,
    ILedgers,
    IThetaSync,
    IManagerFees,
    IDeprecated
{}
