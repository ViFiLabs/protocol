// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {MintLib} from "src/lib/MintLib.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Test-only subclass of `MetaVifi` exposing the internal VARQ mint leg (`MintLib.mint`) so
/// a test can drive it directly, unswapped -- production reaches `MintLib.mint` only through
/// `expansion`, which immediately swaps every minted R forward through the vpAMM and so is
/// parked-book-NEUTRAL: `zR` never rests at a nonzero value across a completed `expansion`
/// call. `Z_R`'s marking convention (`MetaVifi._marks`) needs a test that leaves R
/// parked to pin it at all, and `expansion` structurally cannot be that test.
/// @dev A wrapper over real production code, NOT a fabricated state -- `MintLib.mint` is exercised
/// exactly as written, only reached from a different caller than production uses.
contract MetaVifiHarness is MetaVifi {
    constructor(
        address usdc_,
        address poolManager_,
        uint256 rrMax_,
        address governance_,
        uint256 pauseMax_,
        uint256 defendWindow_,
        uint256 defendCapBps_,
        TerminationParams memory _termination
    )
        // The committed ramp is fixed here: a ninth argument puts `test/Mint.t.sol` over the Yul stack limit.
        MetaVifi(
            usdc_,
            poolManager_,
            rrMax_,
            governance_,
            pauseMax_,
            defendWindow_,
            defendCapBps_,
            _termination,
            DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
        )
    {}

    /// @notice Test-only access to the VARQ mint leg, which production reaches only through
    /// `expansion`. Exposed because `expansion` is parked-book-NEUTRAL -- it swaps the minted
    /// R straight into the pool -- so it cannot exercise a non-trivial `Z_R`, and `Z_R`'s
    /// marking convention needs one.
    /// @dev It needs no lock and no callback: it exists to reach `MintLib.mint`'s bare value math, not
    /// to stand in for the production route. `MintLib.mint` moves no USDC (`expansion` collects it
    /// through its caller's callback), so the caller sends the input to the core before this call.
    /// Pulling it here cost the harness the room under EIP-170.
    function exposed_mint(bytes32 id, uint256 usdcIn) external returns (uint256 ftOut, uint256 rtOut) {
        (ftOut, rtOut,) = MintLib.mint(currencies, rentPerShare, id, usdcIn);
    }

    /// @dev Read through AirlockLib.fullExitR, the same path MetaVifi.removeDepth uses, so the harness
    /// carries no inlined copy of the exit solver either
    function exposed_fullExitR(bytes32 id) external view returns (uint256) {
        return AirlockLib.fullExitR(currencies, poolManager, id);
    }

    /// @notice Runs the same uncapped removal library call that forced loss realization uses.
    function exposed_forcedRemoveDepth(bytes32 id, uint256 rOut)
        external
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        return abi.decode(poolManager.unlock(abi.encode(uint8(0), id, rOut)), (uint256, uint256));
    }

    /// @notice Reaches a deep parked-book fixture using the core's mint and balanced pool push.
    function exposed_unboundedAddDepth(bytes32 id, uint256 usdcFromHub) external {
        poolManager.unlock(abi.encode(uint8(1), id, usdcFromHub));
    }

    /// @notice Closes id through the effect declareTermination and enforceTermination share, and returns navL read
    /// immediately before and after it inside the same call, with the vault's take. Skips the doors' own guards,
    /// the Curator co-sign and the breach clock, so a test reaches the close at once
    /// @dev The lock is opened here, as VifiKeeper opens it for the doors. The close itself is the production
    /// code, run unchanged; only its caller differs
    function exposed_terminateReadingNav(bytes32 id)
        external
        returns (uint256 navBefore, uint256 navAfter, uint256 vaultTake)
    {
        return abi.decode(poolManager.unlock(abi.encode(uint8(2), id, uint256(0))), (uint256, uint256, uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert Errors.Core__NotInLock();
        (uint8 operation, bytes32 id, uint256 amount) = abi.decode(data, (uint8, bytes32, uint256));
        if (operation == 2) {
            if (currencies[id].terminated) revert Errors.Core__CurrencyTerminated(id);
            uint256 navBefore = navL();
            uint256 vaultTake = _runTermination(id, 0, false);
            return abi.encode(navBefore, navL(), vaultTake);
        }
        if (operation == 1) {
            DataTypes.Currency storage c = _currency(id);
            c.hU -= amount;
            (uint256 mintedF, uint256 mintedR) = MintLib.mintLegs(c, id, amount);
            (uint256 rPooled, uint256 fPooled) = AirlockLib.pushvpAMM(poolManager, c, mintedR, mintedF);
            c.zR -= rPooled;
            c.zF -= fPooled;
            _assertLocations(c);
            return bytes("");
        }
        (uint256 rExercised, uint256 usdcToHub) = AirlockLib.removeDepth(currencies, poolManager, id, amount);
        return abi.encode(rExercised, usdcToHub);
    }
}
