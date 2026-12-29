// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { MetaVifiUpgradeableHarness } from "../MetaVifiUpgradeableHarness.sol";
import { CoreLib } from "src/lib/CoreLib.sol";
import { MintLib } from "src/lib/MintLib.sol";
import { DataTypes } from "src/utils/DataTypes.sol";
import { TransientSlot } from "@openzeppelin/contracts/utils/TransientSlot.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { IVARQ } from "src/interfaces/core/IVARQ.sol";
import { VARQLib } from "src/lib/VARQLib.sol";
import { VARQLibExpansionCopy } from "../VARQLibExpansionCopy.sol";
import { Errors } from "src/utils/Errors.sol";

// Views of internal derivations and internal state no external getter returns; each forwards to the
// real internal body over real storage, so the harness adds no arithmetic and no storage of its own.
contract MetaVifiHarness is MetaVifiUpgradeableHarness {
    using TransientSlot for bytes32;
    using TransientSlot for TransientSlot.Uint256Slot;
    using SafeERC20 for IERC20;

    constructor(
        address usdc_,
        address poolManager_,
        uint256 rrMax_,
        address governance_,
        uint256 pauseMax_,
        uint256 defendWindow_,
        uint256 defendCapBps_,
        TerminationParams memory termination_,
        address upgrader_,
        DataTypes.RampParams memory ramp_
    )
        MetaVifiUpgradeableHarness(
            usdc_, poolManager_, rrMax_, governance_, pauseMax_, defendWindow_, defendCapBps_, termination_, upgrader_,
            ramp_
        )
    { }

    // The headroom is derived from the escrow and the redemption supply and never stored.
    function headroomOf(bytes32 id) external view returns (uint256) {
        return CoreLib.headroom(_currency(id));
    }

    // The funding rate is internal; rate is the reference rate the door would read.
    function lambdaOf(bytes32 id, uint256 rate) external view returns (uint256) {
        return CoreLib.lambda(_currency(id), rate); // FINALHEAD: MetaVifi._lambda removed, it forwarded here
    }

    // The redemption leg a mint of deltaU issues at funding rate lam is internal.
    function fundedROf(bytes32 id, uint256 deltaU, uint256 lam) external view returns (uint256) {
        return CoreLib.fundedR(_currency(id), deltaU, lam); // FINALHEAD: MetaVifi._fundedR removed
    }

    // The fee split and the live Guarantor shares the rent divides by are internal.
    function splitFeeOf(bytes32 id, uint256 fee)
        external
        view
        returns (uint256 alphaShare, uint256 betaShare, uint256 liveShares)
    {
        return CoreLib.splitFee(_currency(id), fee); // FINALHEAD: MetaVifi._splitFee removed
    }

    // The unbooked loss and the vault claim in front of it are internal.
    function impairmentResidual() external view returns (uint256 residual, uint256 vaultClaim) {
        return _impairmentResidual();
    }

    // The theta clock map is internal; total, an unregistered id reads the zero clock.
    function thetaClock(bytes32 id) external view returns (DataTypes.ThetaClock memory) {
        return thetaClockOf[id];
    }

    // The theta floor every registration must reach is an internal immutable fixed at construction.
    function thetaMinFloor() external view returns (uint256) {
        return i_thetaMinFloor;
    }

    // Whether a nonReentrant function of the core is on the stack, as the guard itself reads it.
    function entered() external view returns (bool) {
        return _reentrancyGuardEntered();
    }

    // The whole word of the guard's transient slot, read without the boolean view, so a word other than 0 or 1
    // reads as it is and the read never reverts.
    function reentrancyGuardWord() external view returns (uint256) {
        return _reentrancyGuardStorageSlot().asUint256().tload();
    }

    // MS-VS-02's exact-in door: MetaVifi.expansion's body, its forward call running only the exact-in branch.
    function expansionExactInDoor(bytes32 id, int256 amount, address recipient, bytes calldata data)
        external
        inLock
        nonReentrant
        notTerminated(id)
        whenNotPaused(id)
        returns (uint256 usdcIn, uint256 ftOut)
    {
        if (amount == 0) revert Errors.Core__ZeroAmount();
        DataTypes.Currency storage c = _currency(id);

        (uint256 filled, uint256 otcFt, uint256 rest) =
            VARQLibExpansionCopy.expansionExactInDoor(otcOf, rentPerShare, currencies, poolManager, id, amount);
        usdcIn = filled + rest;
        if (rest > 0) {
            // FINALHEAD: MetaVifi._mint moved to MintLib.mint, the body MintLib.expansion runs
            (uint256 mintedF, uint256 mintedR,) = MintLib.mint(currencies, rentPerShare, id, rest);
            uint256 swapF = VARQLib.swapRForF(poolManager, c, mintedR);
            c.zR -= mintedR; // the minted redemption tokens leave the parked book for the pool
            c.zF += swapF; // the fiat tokens the pool swapped back
            ftOut = mintedF + swapF;
            c.zF -= ftOut; // paid out below
        }
        ftOut += otcFt;
        if (amount > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
            uint256 want = uint256(amount);
            if (ftOut < want) revert Errors.Core__ExactOutShortfall(ftOut, want);
            c.zF += ftOut - want; // the rounding surplus stays parked
            ftOut = want;
        }

        if (rest > 0) emit IVARQ.Expansion(id, recipient, rest, ftOut - otcFt);

        VARQLib.collect(usdc, id, usdcIn, data); // the caller pays the USDC in its callback
        _payOut(IERC20(address(c.ft)), recipient, ftOut);

        _syncTheta(id);
        _assertLocations(c);
    }

    // MS-VS-02's exact-out door: MetaVifi.expansion's body, its forward call running only the exact-out branch.
    function expansionExactOutDoor(bytes32 id, int256 amount, address recipient, bytes calldata data)
        external
        inLock
        nonReentrant
        notTerminated(id)
        whenNotPaused(id)
        returns (uint256 usdcIn, uint256 ftOut)
    {
        if (amount == 0) revert Errors.Core__ZeroAmount();
        DataTypes.Currency storage c = _currency(id);

        (uint256 filled, uint256 otcFt, uint256 rest) =
            VARQLibExpansionCopy.expansionExactOutDoor(otcOf, rentPerShare, currencies, poolManager, id, amount);
        usdcIn = filled + rest;
        if (rest > 0) {
            // FINALHEAD: MetaVifi._mint moved to MintLib.mint, the body MintLib.expansion runs
            (uint256 mintedF, uint256 mintedR,) = MintLib.mint(currencies, rentPerShare, id, rest);
            uint256 swapF = VARQLib.swapRForF(poolManager, c, mintedR);
            c.zR -= mintedR; // the minted redemption tokens leave the parked book for the pool
            c.zF += swapF; // the fiat tokens the pool swapped back
            ftOut = mintedF + swapF;
            c.zF -= ftOut; // paid out below
        }
        ftOut += otcFt;
        if (amount > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
            uint256 want = uint256(amount);
            if (ftOut < want) revert Errors.Core__ExactOutShortfall(ftOut, want);
            c.zF += ftOut - want; // the rounding surplus stays parked
            ftOut = want;
        }

        if (rest > 0) emit IVARQ.Expansion(id, recipient, rest, ftOut - otcFt);

        VARQLib.collect(usdc, id, usdcIn, data); // the caller pays the USDC in its callback
        _payOut(IERC20(address(c.ft)), recipient, ftOut);

        _syncTheta(id);
        _assertLocations(c);
    }

    // The vpAMM position's fiat leg at the live price, as CoreLib.reserves reads it; zero for an unregistered id,
    // so an invariant can read it in every state.
    function poolFiatOf(bytes32 id) external view returns (uint256 yF) {
        DataTypes.Currency storage c = currencies[id];
        if (address(c.ft) == address(0)) return 0;
        (, yF) = CoreLib.reserves(poolManager, c);
    }

    // The vpAMM position's redemption leg at the live price, as CoreLib.reserves reads it; zero if unregistered.
    function poolRedemptionOf(bytes32 id) external view returns (uint256 xR) {
        DataTypes.Currency storage c = currencies[id];
        if (address(c.ft) == address(0)) return 0;
        (xR,) = CoreLib.reserves(poolManager, c);
    }
}
