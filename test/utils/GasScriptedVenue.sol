// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice A cash venue whose every call the core makes can be scripted to misbehave, one call at a time.
/// @dev It is not a `BaseAYCAdapter`, so `principal` is scriptable too. A call reads its mode first thing, so
/// `ReportGas` and `NeedsGas` see the same gas at the same point.
contract GasScriptedVenue {
    using SafeERC20 for IERC20;

    enum Mode {
        Honest,
        Burn, // spends every unit of gas it is given
        Revert, // reverts with a string
        HugeRevert, // reverts with a payload of `arg` bytes
        NeedsGas, // reverts unless it enters with `arg` gas
        ReportGas, // answers with the gas it entered with
        Spend, // spends `arg` gas and then answers honestly
        FrictionOnPart, // withdrawExact only: refuses a part pull with the friction error; a full pull needs `arg` gas
        ShortReturn, // withdrawExact only: pays, then succeeds with no return data
        LongReturn, // withdrawExact only: pays, then returns three words, the first being the answer
        SpendThenFriction // withdrawExact only: spends `arg` gas, then refuses with the friction error, part or full pull
    }

    struct Script {
        Mode mode;
        uint256 arg;
    }

    address internal immutable i_metaVifi;
    IERC20 internal immutable i_usdc;
    uint256 internal basis;
    // What `withdrawableNow` reports when it is honest, at most the venue's balance
    uint256 public liquidityCap = type(uint256).max;
    mapping(bytes4 selector => Script) public scripts;

    constructor(address _metaVifi, address _usdc) {
        i_metaVifi = _metaVifi;
        i_usdc = IERC20(_usdc);
    }

    function script(bytes4 selector, Mode mode, uint256 arg) external {
        scripts[selector] = Script(mode, arg);
    }

    /// @dev Scripts every read the core makes to the same mode: valuation, price time, liquidity, principal
    function scriptReads(Mode mode, uint256 arg) external {
        scripts[IBaseAYCAdapter.valuationInUSDC.selector] = Script(mode, arg);
        scripts[IBaseAYCAdapter.priceUpdatedAt.selector] = Script(mode, arg);
        scripts[IBaseAYCAdapter.withdrawableNow.selector] = Script(mode, arg);
        scripts[IBaseAYCAdapter.principal.selector] = Script(mode, arg);
    }

    function setLiquidityCap(uint256 value) external {
        liquidityCap = value;
    }

    /// @dev Takes USDC out of the venue, as a loss
    function lose(uint256 amount) external {
        i_usdc.safeTransfer(address(0xdead), amount);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    What the core calls                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function valuationInUSDC() external view returns (uint256) {
        uint256 entry = gasleft();
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.valuationInUSDC.selector, entry);
        return reported ? answer : i_usdc.balanceOf(address(this));
    }

    function priceUpdatedAt() external view returns (uint256) {
        uint256 entry = gasleft();
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.priceUpdatedAt.selector, entry);
        return reported ? answer : block.timestamp;
    }

    function withdrawableNow() external view returns (uint256) {
        uint256 entry = gasleft();
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.withdrawableNow.selector, entry);
        if (reported) return answer;
        uint256 held = i_usdc.balanceOf(address(this));
        return held < liquidityCap ? held : liquidityCap;
    }

    function principal() external view returns (uint256) {
        uint256 entry = gasleft();
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.principal.selector, entry);
        return reported ? answer : basis;
    }

    function withdrawExact(uint256 usdcOut, address to) external returns (uint256) {
        uint256 entry = gasleft();
        Script memory s = scripts[IBaseAYCAdapter.withdrawExact.selector];
        if (s.mode == Mode.FrictionOnPart && usdcOut < i_usdc.balanceOf(address(this))) {
            revert Errors.AYCAdapter__WithdrawFrictionExceeded(usdcOut, usdcOut + 3);
        }
        if (s.mode == Mode.FrictionOnPart) require(entry >= s.arg, "GasScriptedVenue: needs more gas");
        if (s.mode == Mode.SpendThenFriction) {
            uint256 start = gasleft();
            while (start - gasleft() < s.arg) {}
            revert Errors.AYCAdapter__WithdrawFrictionExceeded(usdcOut, usdcOut + 3);
        }
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.withdrawExact.selector, entry);
        if (reported) return answer;
        basis = usdcOut >= basis ? 0 : basis - usdcOut;
        i_usdc.safeTransfer(to, usdcOut);
        Mode mode = scripts[IBaseAYCAdapter.withdrawExact.selector].mode;
        if (mode == Mode.ShortReturn) {
            assembly ("memory-safe") {
                return(0, 0)
            }
        }
        if (mode == Mode.LongReturn) {
            assembly ("memory-safe") {
                mstore(0, usdcOut)
                mstore(0x20, 0)
                mstore(0x40, 0)
                return(0, 0x60)
            }
        }
        return usdcOut;
    }

    /// @dev With `deposit` scripted to Burn or Spend, the deposit succeeds and every valuation read after it does the same
    function deposit(uint256 usdcIn) external {
        basis += usdcIn;
        i_usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        Script memory afterDeposit = scripts[IBaseAYCAdapter.deposit.selector];
        if (afterDeposit.mode == Mode.Burn || afterDeposit.mode == Mode.Spend) {
            scripts[IBaseAYCAdapter.valuationInUSDC.selector] = afterDeposit;
        }
    }

    function sweep(address to) external returns (uint256 paid) {
        paid = i_usdc.balanceOf(address(this));
        i_usdc.safeTransfer(to, paid);
    }

    function metaVifi() external view returns (address) {
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.metaVifi.selector, gasleft());
        return reported ? address(uint160(answer)) : i_metaVifi;
    }

    function usdc() external view returns (IERC20) {
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.usdc.selector, gasleft());
        return reported ? IERC20(address(uint160(answer))) : i_usdc;
    }

    function isSynchronous() external view returns (bool) {
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.isSynchronous.selector, gasleft());
        return reported ? answer != 0 : true;
    }

    function valuationRoundingBound() external view returns (uint256) {
        (bool reported, uint256 answer) = _misbehave(IBaseAYCAdapter.valuationRoundingBound.selector, gasleft());
        return reported ? answer : 0;
    }

    /// @dev Misbehaves as scripted. A true first value means the second is the answer
    function _misbehave(bytes4 selector, uint256 entry) internal view returns (bool, uint256) {
        Script memory s = scripts[selector];
        if (s.mode == Mode.Burn) {
            while (scripts[selector].mode == Mode.Burn) {}
        } else if (s.mode == Mode.Revert) {
            revert("GasScriptedVenue: refused");
        } else if (s.mode == Mode.HugeRevert) {
            uint256 size = s.arg;
            assembly ("memory-safe") {
                mstore(0, shl(224, 0xdeadbeef))
                revert(0, size)
            }
        } else if (s.mode == Mode.NeedsGas) {
            require(entry >= s.arg, "GasScriptedVenue: needs more gas");
        } else if (s.mode == Mode.ReportGas) {
            return (true, entry);
        } else if (s.mode == Mode.Spend) {
            uint256 start = gasleft();
            while (start - gasleft() < s.arg) {}
        }
        return (false, 0);
    }
}
