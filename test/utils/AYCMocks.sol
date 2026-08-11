// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAYCAdapter} from "src/interfaces/IAYCAdapter.sol";

/// @notice One adversarial adapter per way the read boundary can be attacked.
/// @dev AGENTS 13's one-mock-per-trust-boundary rule. An admitted adapter is the
/// only untrusted code I7 reaches, so each behaviour it could choose gets a
/// contract that chooses it.

/// @dev The honest case, for contrast.
contract HonestAdapter is IAYCAdapter {
    uint256 private immutable i_value;

    constructor(uint256 value) {
        i_value = value;
    }

    function valuationInUSDC() external view returns (uint256) {
        return i_value;
    }
}

/// @dev The honest case with a movable valuation, so a suite can drive a
/// position up and down across successive marks the way an asset actually does.
contract SettableAdapter is IAYCAdapter {
    uint256 private s_value;

    constructor(uint256 value) {
        s_value = value;
    }

    function set(uint256 value) external {
        s_value = value;
    }

    function valuationInUSDC() external view returns (uint256) {
        return s_value;
    }
}

/// @dev Reverts on every read. The core must survive it; I7 must not.
contract RevertingAdapter is IAYCAdapter {
    error Nope();

    function valuationInUSDC() external pure returns (uint256) {
        revert Nope();
    }
}

/// @dev Reverts with no reason string, the shape a `require(false)` leaves.
contract SilentlyRevertingAdapter is IAYCAdapter {
    function valuationInUSDC() external pure returns (uint256) {
        assembly ("memory-safe") {
            revert(0, 0)
        }
    }
}

/// @dev Burns gas until it is taken away. The read boundary's cap is the only
/// thing between this and a protocol that cannot close a lock.
contract GasHeavyAdapter is IAYCAdapter {
    function valuationInUSDC() external view returns (uint256 total) {
        for (uint256 i = 0; i < type(uint256).max; i++) {
            total += uint256(blockhash(block.number - 1)) % (i + 1);
        }
    }
}

/// @dev Reports a value no real custody can reach. The boundary must contain
/// the return VALUE, not only the call: undecoded past `MAX_REPORTABLE` this
/// would panic checked arithmetic in the caller's own frame.
contract OversizedAdapter is IAYCAdapter {
    function valuationInUSDC() external pure returns (uint256) {
        return type(uint256).max;
    }
}

/// @dev Returns less than a word, so a naive decode would read past the end.
contract ShortReturnAdapter {
    fallback() external {
        assembly ("memory-safe") {
            mstore(0, 1)
            return(0, 8)
        }
    }
}

/// @dev Declares the read non-view and mutates. The interface says `view`; this
/// is the contract that does not honour it, which is why the boundary uses
/// `staticcall` rather than trusting the declaration.
contract MutatingAdapter {
    uint256 public touched;

    function valuationInUSDC() external returns (uint256) {
        touched += 1;
        return 1_000e6;
    }
}

/// @dev Attempts to re-enter its caller mid-read. Under `staticcall` the
/// re-entry cannot mutate, so the call fails rather than succeeding halfway.
contract ReentrantAdapter {
    address public target;
    bytes public payload;

    function arm(address _target, bytes calldata _payload) external {
        target = _target;
        payload = _payload;
    }

    function valuationInUSDC() external returns (uint256) {
        (bool ok,) = target.call(payload);
        return ok ? 1_000e6 : 0;
    }
}

/// @dev A minimal ERC-4626-shaped savings vault: the two members the adapter
/// reads, with the price per share settable so a suite can drive accrual.
contract MockSavingsVault {
    mapping(address holder => uint256) private s_balance;
    uint256 private s_rate = 1e18;

    function setBalance(address holder, uint256 amount) external {
        s_balance[holder] = amount;
    }

    function setRate(uint256 rate) external {
        s_rate = rate;
    }

    function balanceOf(address holder) external view returns (uint256) {
        return s_balance[holder];
    }

    function convertToAssets(uint256 shares) public view returns (uint256) {
        return (shares * s_rate) / 1e18;
    }
}

/// @dev Spark's cross-chain SSR oracle, at the two members the adapter reads.
/// The rate is a ray, as the real one returns.
contract MockSSROracle {
    uint256 private s_rate = 1e27;
    uint256 private s_rho;

    function setRate(uint256 rate) external {
        s_rate = rate;
    }

    function setRho(uint256 rho) external {
        s_rho = rho;
    }

    function getConversionRate() external view returns (uint256) {
        return s_rate;
    }

    function getRho() external view returns (uint256) {
        return s_rho;
    }
}
