// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Writes a Unix time as the date text the Central Bank of Nigeria prints, for example
/// "December-04-2026", so a proof can carry the observation date of a given moment.
/// @dev An independent implementation of the calendar, so a test that feeds this text to the parser checks
/// the parser against a second algorithm and not against a copy of itself.
library DateText {
    uint256 internal constant DAYS_FROM_0000_03_01_TO_EPOCH = 719_468;
    uint256 internal constant DAYS_PER_ERA = 146_097;

    /// @dev The UTC day that contains `timestamp`.
    function format(uint256 timestamp) internal pure returns (string memory) {
        return formatDay(timestamp / 1 days);
    }

    /// @dev The date of the day that is `epochDay` days after 1970-01-01.
    function formatDay(uint256 epochDay) internal pure returns (string memory) {
        uint256 z = epochDay + DAYS_FROM_0000_03_01_TO_EPOCH;
        uint256 era = z / DAYS_PER_ERA;
        uint256 dayOfEra = z - era * DAYS_PER_ERA;
        uint256 yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
        uint256 year = yearOfEra + era * 400;
        uint256 dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
        uint256 monthIndex = (5 * dayOfYear + 2) / 153; // 0 is March
        uint256 day = dayOfYear - (153 * monthIndex + 2) / 5 + 1;
        uint256 month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9;
        if (month <= 2) year++;
        return string.concat(_monthName(month), "-", _pad(day, 2), "-", _pad(year, 4));
    }

    function _monthName(uint256 month) private pure returns (string memory) {
        string[12] memory names = [
            "January",
            "February",
            "March",
            "April",
            "May",
            "June",
            "July",
            "August",
            "September",
            "October",
            "November",
            "December"
        ];
        return names[month - 1];
    }

    function _pad(uint256 value, uint256 width) private pure returns (string memory) {
        bytes memory out = new bytes(width);
        for (uint256 i = width; i > 0; i--) {
            out[i - 1] = bytes1(uint8(48 + value % 10));
            value /= 10;
        }
        return string(out);
    }
}
