// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AYCRead} from "src/libraries/AYCRead.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The admitted-adapter set, and the custody sum taken over it.
/// @dev PROVISIONAL, and deliberately small for that reason. This is the first
/// thing that joins the core to its adapters: before it, `CoreStorage.ayc` was
/// written by nothing and readable by no enumeration, so I7's `Σ_i
/// valuationInUSDC(adapter_i)` had no set to range over. #42 adds it because no
/// other issue did.
///
/// **How adapters are registered is an open decision on #81**, which weighs
/// three shapes: this stored array, a caller-supplied list the core validates
/// for completeness, and a running aggregate maintained by `mark` that would
/// need no enumeration and would take the external calls off the close path
/// entirely. The third would make most of this library redundant and would move
/// the `AYCRead` boundary from the checkpoint to the keeper path. Nothing here
/// should be read as settled; it exists so the join is reachable and testable
/// rather than deferred to a ticket that does not own it.
library AYCRegistry {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The BPS denominator for each adapter's admission haircut.
    uint256 private constant TOTAL_BPS = 10_000;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Admission                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Admits an adapter and fixes its risk row.
    /// @dev The Aave-shaped stewardship of spec 2.4: one Curator lists an asset
    ///      and fixes its per-asset parameters at admission, with no
    ///      class-level machinery. The full admission mechanics - the timelock,
    ///      the Guardian veto, and the exposure-cap ramp schedule - live in a
    ///      spec that is not written, so the gate on the entrypoint is minimal
    ///      for now, the same MVP posture #36 takes for genesis.
    /// @param s The core's namespaced storage.
    /// @param adapter The adapter being admitted; its address is its identity.
    /// @param params The admission bundle spec 2.4 fixes at listing.
    function list(DataTypes.CoreStorage storage s, address adapter, DataTypes.AdmissionParams calldata params)
        internal
    {
        require(adapter != address(0), Errors.AYC__ZeroAddress());
        require(!isAdmitted(s, adapter), Errors.AYC__AlreadyAdmitted(adapter));

        // A zero cap is what `isAdmitted` reads, so admitting at zero would
        // append an adapter the set could never see - a silent no-op.
        require(params.exposureCap != 0, Errors.AYC__ZeroExposureCap());

        // A zero band would freeze the mark's gain allowance at zero for the
        // position's whole life, with no setter to repair it. The band's
        // compiled range is #48's ruling; unrepresentable-at-zero is this
        // constructor's own floor, same as the cap above.
        require(params.trustBand != 0, Errors.AYC__ZeroTrustBand());

        // A haircut above 100% underflows `netValuationOf` inside the loop
        // every mark runs over every adapter, so one bad listing would brick
        // marking for all of them - permanently, with no delist. Same posture
        // as the band: the compiled range is #48's, the unrepresentable
        // extreme is this constructor's.
        require(params.haircut <= TOTAL_BPS, Errors.AYC__HaircutExceedsTotal());

        // The position opens at a zero balance: admission grants the right to
        // hold value, it does not book any. `params.validAt` is deliberately
        // unread - it is the stamp `afterTimelock` consumes, and that modifier
        // class is unbuilt (see `ViFiCore.onlyGovernance`).
        DataTypes.AYCPosition storage position = s.ayc[adapter];
        position.exposureCap = params.exposureCap;
        position.haircut = params.haircut;
        position.trustBand = params.trustBand;
        position.staleness = params.staleness;
        position.harvestCadence = params.harvestCadence;

        s.adapters.push(adapter);
    }

    /// @dev Admission is the non-zero exposure cap, not array membership: the
    /// array is never compacted, so presence in it outlives admission.
    function isAdmitted(DataTypes.CoreStorage storage s, address adapter) internal view returns (bool) {
        return s.ayc[adapter].exposureCap != 0;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The custody sum                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The haircut custody value of every admitted adapter, 6d.
    /// @dev I7's `Σ_i valuationInUSDC(adapter_i)` term. Each read goes through
    ///      the `AYCRead` boundary, so one reverting or gas-heavy adapter
    ///      contributes nothing rather than reverting the sum - which is the
    ///      whole point of that boundary, and the reason this returns the
    ///      unreadable count alongside the total instead of hiding it.
    ///
    ///      **What a caller does with `unreadable` is not decided here**, and
    ///      is #115's to rule: treating a silent adapter as zero tightens the
    ///      bound and fails safe, but lets one broken adapter fail I7 for the
    ///      whole protocol; carrying its last booked balance keeps the close
    ///      alive against a number nothing currently confirms. This library
    ///      reports both and chooses neither. Note the mark's own reader
    ///      (`Airlock._recognizedAssets`) DID choose - a silent sibling
    ///      carries its book there - so the two readers diverge until #115
    ///      rules once, for both.
    ///
    ///      The haircut is applied per adapter, at its own admitted rate, so a
    ///      generous cap on one asset cannot subsidize another's discount.
    /// @param s The core's namespaced storage.
    /// @return total The haircut sum over adapters that answered, 6d.
    /// @return unreadable How many admitted adapters did not answer.
    function custodyValuation(DataTypes.CoreStorage storage s)
        internal
        view
        returns (uint256 total, uint256 unreadable)
    {
        // No admitted-check inside the loop: `list` is the only writer of the
        // array and always sets a non-zero cap, so every member is admitted by
        // construction. A skip here could not fire, and a guard that cannot
        // fire reads as a threat model that does not exist (AGENTS 11). The
        // ticket that introduces de-admission adds it back with its own test.
        uint256 len = s.adapters.length;
        for (uint256 i = 0; i < len; i++) {
            (bool ok, uint256 net) = netValuationOf(s, s.adapters[i]);
            if (!ok) {
                unreadable++;
                continue;
            }
            total += net;
        }
    }

    /// @notice One adapter's custody value after its own haircut, 6d.
    /// @dev The single place the haircut is applied, so the custody sum above
    ///      and the signed mark (`Airlock.mark`) can never disagree about what
    ///      an adapter is worth.
    ///
    ///      **The exposure cap does not enter here.** It bounds principal at
    ///      deployment, and an AYC's value grows monotonically after that, so
    ///      clamping the live valuation would confiscate accrued yield the
    ///      moment a healthy position matured past its cap - certain rather
    ///      than exceptional. What a mis-reported number can BOOK is bounded
    ///      at the mark's gain ceilings (`Airlock.mark`); the remaining
    ///      defences are #115's.
    ///
    ///      Quoted in the adapter's own unit - USDC's native 6d, the unit
    ///      `valuationInUSDC` returns and the unit `USDC.balanceOf(core)` is
    ///      summed against in I7. The 18d ledger crossing happens at the write
    ///      boundary in `Airlock.mark`, never here.
    /// @return ok Whether the adapter answered its read at all.
    /// @return net Its haircut value, 6d; zero when `ok` is false.
    function netValuationOf(DataTypes.CoreStorage storage s, address adapter)
        internal
        view
        returns (bool ok, uint256 net)
    {
        uint256 gross;
        (ok, gross) = AYCRead.valuationOf(adapter);
        if (!ok) return (false, 0);

        net = gross - (gross * s.ayc[adapter].haircut) / TOTAL_BPS;
    }
}
