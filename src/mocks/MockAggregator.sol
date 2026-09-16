// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AggregatorV3Interface} from "@chainlink/v0.8/shared/interfaces/AggregatorV3Interface.sol";

/// @notice A settable Chainlink aggregator for a chain that has no such feed. TESTNET ONLY:
/// Base Sepolia publishes nine feeds and NGN/USD is not one of them.
/// @dev `autoRefresh` is the one deviation from a real feed: true returns `updatedAt =
/// block.timestamp`, so an unattended testnet never trips `ChainlinkRateSource`'s 2-day
/// `maxAge`; false keeps the stored timestamp, which is what a staleness test drives.
contract MockAggregator is AggregatorV3Interface {
    error NotOwner();
    error NonPositiveAnswer();
    error NoSuchRound(uint80 roundId);

    uint8 private immutable _decimals;
    address public immutable owner;
    bool public immutable autoRefresh;
    int256 private _answer;
    uint256 private _updatedAt;

    constructor(uint8 decimals_, int256 initialAnswer, bool autoRefresh_) {
        _decimals = decimals_;
        owner = msg.sender;
        autoRefresh = autoRefresh_;
        _set(initialAnswer);
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    /// @notice Replaces the answer, stamped at `block.timestamp`. Direction and scale match the
    /// mainnet `NGN / USD` feed: USD per unit of local currency at `decimals_` dp.
    function setAnswer(int256 answer) external onlyOwner {
        _set(answer);
    }

    function decimals() external view returns (uint8) {
        return _decimals;
    }

    function description() external pure returns (string memory) {
        return "NGN / USD (mock)";
    }

    function version() external pure returns (uint256) {
        return 1;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (1, _answer, _updatedAt, autoRefresh ? block.timestamp : _updatedAt, 1);
    }

    function getRoundData(uint80 roundId) external view returns (uint80, int256, uint256, uint256, uint80) {
        if (roundId != 1) revert NoSuchRound(roundId);
        return (1, _answer, _updatedAt, autoRefresh ? block.timestamp : _updatedAt, 1);
    }

    function _set(int256 answer) private {
        if (answer <= 0) revert NonPositiveAnswer();
        _answer = answer;
        _updatedAt = block.timestamp;
    }
}
