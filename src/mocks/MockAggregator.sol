// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AggregatorV3Interface} from "@chainlink/v0.8/shared/interfaces/AggregatorV3Interface.sol";

/// @notice A settable Chainlink aggregator for a chain that has no such feed. TESTNET ONLY.
/// Base Sepolia runs nine feeds and NGN/USD is not one of them (`docs/sepolia-recon.md` §1),
/// so the testnet VFE needs a feed it can write. Never deploy this to a production chain.
/// @dev ONLY THE TWO MEMBERS `ChainlinkRateSource` CALLS MATTER, and they are the two that
/// have to differ from a real feed. `decimals()` is fixed at construction. `latestRoundData`
/// returns the stored answer, and `autoRefresh` decides what `updatedAt` says: true returns
/// `block.timestamp`, so the feed can never go stale and an unattended testnet keeps quoting;
/// false returns the stored timestamp, which is the shape a real feed has and the one a test
/// needs to drive `StaleRate`. A real feed is the false shape; true is the deliberate
/// testnet-only deviation.
/// @dev `answer` is USD per unit of local currency at `decimals_` dp, the same direction as
/// the mainnet `NGN / USD` feed. `ChainlinkRateSource` inverts it.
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

    /// @notice Replaces the published answer and stamps the update at `block.timestamp`.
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
