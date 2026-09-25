// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AggregatorV3Interface} from "@chainlink/v0.8/shared/interfaces/AggregatorV3Interface.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";

/// @notice O_R from Chainlink's NGN/USD feed, inverted to NGN per USD in WAD.
/// @dev The feed publishes USD per NGN. It tracks the CBN NFEM window to 0.005% but lags
/// the print by about a day; `OracleZk` remains the production source, which
/// is why this sits behind `IRateSource` and not inline in the core.
contract ChainlinkRateSource is IRateSource {
    error StaleRate();
    error BadRate();

    /// @notice `maxAge_` outside the compiled range `[LOWER_BOUND_MAX_AGE, UPPER_BOUND_MAX_AGE]`.
    error MaxAgeOutOfRange(uint256 maxAge);

    /// @notice The compiled floor under canon's `tau_stale`.
    /// @dev BELOW A DAY THE BOUND IS TIGHTER THAN THE FEED'S OWN CADENCE. This feed tracks the
    /// CBN NFEM window but lags the print by about a day, so a staleness bound under 24h would
    /// reject a feed that is behaving exactly as designed, on an ordinary weekday.
    uint256 internal constant LOWER_BOUND_MAX_AGE = 24 hours;

    /// @notice The compiled ceiling over it.
    /// @dev PAST A FORTNIGHT THE CHECK STOPS BEING A STALENESS CHECK. `O_R` prices every mint and
    /// every exit; a two-week-old print of a managed-float currency is not a price, and a bound
    /// that admitted one would be a guard in name only.
    uint256 internal constant UPPER_BOUND_MAX_AGE = 14 days;

    AggregatorV3Interface internal immutable feed;
    uint256 internal immutable maxAge;

    /// @dev `maxAge` IS CANON'S `tau_stale` AND IT IS 72 HOURS BY DEFAULT, NOT 48 (D79). The
    /// hardcoded `2 days` this replaces was a latent bug rather than a conservative choice: NGN
    /// is not a G12 currency and the forex market closes for roughly 49 HOURS every weekend, so
    /// a feed that is legitimately stale-but-correct breaches a 48-hour bound every single
    /// Sunday. Every mint and every exit reads `O_R`, so that is a weekly protocol outage
    /// produced by a correctly-functioning oracle. 72 hours clears the closure with a day in
    /// hand; it is the reason the parameter has the value it has, which is why it is written
    /// here and not only in config.
    constructor(address feed_, uint256 maxAge_) {
        if (maxAge_ < LOWER_BOUND_MAX_AGE || maxAge_ > UPPER_BOUND_MAX_AGE) revert MaxAgeOutOfRange(maxAge_);
        feed = AggregatorV3Interface(feed_);
        maxAge = maxAge_;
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
