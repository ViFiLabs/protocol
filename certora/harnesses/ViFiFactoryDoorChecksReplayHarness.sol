// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {MAX_ALPHA_BPS} from "src/interfaces/core/IRent.sol";
import {IHookBeacon} from "src/interfaces/IHookBeacon.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {Errors} from "src/utils/Errors.sol";

// A control's harness, never a row: createCurrency's checks replayed line for line in a function that stops at the
// gate's binding read, so its calls resolve where the door's own calls from the amplification check on do not.
// Imported through the src remapping, as ViFiFactoryHarness is. A bridge checks the replay against the door's lines.
contract ViFiFactoryDoorChecksReplayHarness is ViFiFactory {
    constructor(
        MetaVifi meta_,
        uint256 maxGamma_,
        address vpammHook_,
        address oracleGate_,
        address ssammBeacon_,
        address varqBeacon_,
        address vpammBeacon_
    ) ViFiFactory(meta_, maxGamma_, vpammHook_, oracleGate_, ssammBeacon_, varqBeacon_, vpammBeacon_)
    {}

    // The door's checks byte for byte, from its keeper check to its binding read; nothing is built.
    function replayCreateCurrencyChecks(CurrencyParams calldata p) external returns (bytes32 id) {
        if (msg.sender != meta.keeper()) revert Errors.Factory__NotKeeper();
        require(p.rateSource == i_oracleGate, Errors.Factory__OracleGateRequired());
        if (p.ssammA == 0 || p.ssammA >= MAX_SSAMM_A) revert Errors.Factory__AmplificationOutOfRange(p.ssammA);
        if (p.ssammFee != 0) revert Errors.Factory__ssAMMFeeUnsupported(p.ssammFee);
        if (p.vpammFee != 0) revert Errors.Factory__vpAMMFeeUnsupported(p.vpammFee);
        if (p.gamma > i_maxGamma) revert Errors.Factory__FeeRateOutOfRange(p.gamma);
        if (p.alphaBps > MAX_ALPHA_BPS) revert Errors.Factory__AlphaShareOutOfRange(p.alphaBps);
        // A listed proxy runs the beacon's logic, so it has the beacon's flags, core and PoolManager.
        if (!IHookBeacon(ssammBeacon).isProxy(p.ssammHook)) revert Errors.Factory__HookNotProxy(p.ssammHook);
        if (!IHookBeacon(varqBeacon).isProxy(p.varqHook)) revert Errors.Factory__HookNotProxy(p.varqHook);
        _checkssAMMParams(p.ssammHook, p.ssammA);

        id = keccak256(bytes(p.currencyName));
        // registerCurrency and bindProofRequest are separate Curator calls, so a fresh nonzero rate
        // proves only the first; a currency goes live only once its proof request is bound as well.
        uint256 oR = IRateSource(i_oracleGate).rate(id);
        require(oR != 0 && !IRateSource(i_oracleGate).isStale(id), Errors.Factory__OracleGateRequired());
        require(IOracleGate(i_oracleGate).isBound(id), Errors.Factory__ProofRequestUnbound());
    }
}
