// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AggregatorV3Interface} from "@chainlink/v0.8/shared/interfaces/AggregatorV3Interface.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";

/// @notice O_R from Chainlink's NGN/USD feed, inverted to NGN per USD in WAD.
/// @dev The feed publishes USD per NGN. It tracks the CBN NFEM window to 0.005% but lags
/// the print by about a day (DESIGN.md D8); `OracleZk` remains the production source, which
/// is why this sits behind `IRateSource` and not inline in the core.
contract ChainlinkRateSource is IRateSource {
    error StaleRate();
    error BadRate();

    AggregatorV3Interface internal immutable feed;
    uint256 internal immutable maxAge;

    constructor(address feed_) {
        feed = AggregatorV3Interface(feed_);
        maxAge = 2 days; // the feed lags the CBN print by ~1 day; 2 days is one print of slack
    }

    function rate() external view returns (uint256) {
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        if (answer <= 0) revert BadRate();
        if (block.timestamp > updatedAt + maxAge) revert StaleRate();
        // answer is USD per NGN at `decimals()` dp; invert to NGN per USD in WAD.
        // forge-lint: disable-next-line(unsafe-typecast) , answer <= 0 already reverted BadRate above, so answer is a positive int256 and every positive int256 fits in uint256
        return (1e18 * (10 ** feed.decimals())) / uint256(answer);
    }
}
