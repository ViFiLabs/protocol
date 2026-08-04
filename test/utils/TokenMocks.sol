// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiRouter} from "src/interfaces/IViFiRouter.sol";

/// @notice Minimal ERC-20 for the clearing suites: configurable decimals so
/// one mock covers USDC (6d) and rwaFiat wrappers (d_i), public mint for
/// seeding. Test-only - never deployed.
contract MockToken {
    string public name;
    string public symbol;
    uint8 public immutable decimals;

    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    constructor(string memory _name, string memory _symbol, uint8 _decimals) {
        name = _name;
        symbol = _symbol;
        decimals = _decimals;
    }

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external virtual returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external virtual returns (bool) {
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

/// @notice Adversarial mock for the settle boundary (one mock per trust
/// boundary, AGENTS 13): skims a fee on every transfer, so the receiver
/// credits less than the sender paid. Settle must credit the measured diff.
contract FeeOnTransferToken is MockToken {
    uint256 public immutable feeBps;

    constructor(uint256 _feeBps) MockToken("FeeToken", "FEE", 18) {
        feeBps = _feeBps;
    }

    function transfer(address to, uint256 amount) external override returns (bool) {
        uint256 fee = amount * feeBps / 10_000;
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount - fee; // the fee evaporates
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external override returns (bool) {
        allowance[from][msg.sender] -= amount;
        uint256 fee = amount * feeBps / 10_000;
        balanceOf[from] -= amount;
        balanceOf[to] += amount - fee;
        return true;
    }
}

/// @notice Adversarial mock for the take boundary: every transfer reverts, so
/// the outbound leg must bubble the failure instead of stranding the debit.
contract RevertingToken is MockToken {
    constructor() MockToken("RevertingToken", "NOPE", 18) {}

    function transfer(address, uint256) external pure override returns (bool) {
        revert("RevertingToken: transfer disabled");
    }
}

/// @notice Adversarial inbound token: the router's allowance pull reverts.
contract RevertingTransferFromToken is MockToken {
    constructor() MockToken("RevertingPullToken", "NO_PULL", 18) {}

    function transferFrom(address, address, uint256) external pure override returns (bool) {
        revert("RevertingTransferFromToken: transfer disabled");
    }
}

/// @notice Adversarial inbound token that re-enters the router during payment.
contract ReentrantRouterToken is MockToken {
    IViFiRouter internal router;

    constructor() MockToken("ReentrantRouterToken", "RRT", 18) {}

    function setRouter(IViFiRouter _router) external {
        router = _router;
    }

    function transferFrom(address from, address to, uint256 amount) external override returns (bool) {
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;

        uint256[] memory actions = new uint256[](0);
        bytes[] memory params = new bytes[](0);
        router.execute(abi.encode(actions, params), type(uint256).max);
        return true;
    }
}
