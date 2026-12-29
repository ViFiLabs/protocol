/* ── MUTATION OracleZk #111 ──────────────────────────────
 * @desc:   the date reader returns one second past the day's midnight.
 * @rules:  hlRpParseDateReturnsAMidnightFrom1970To9999
 * @conf:   certora/confs/oracle/ReclaimProofUtils/properties_parse_date.conf
 * @target: src/lib/ReclaimProofUtils.sol
 * Was:     (_midnight, :397) return elapsed * 1 days;
 * Now:     return elapsed * 1 days + 1;
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Strict JSON field extraction and decimal parsing for signed Reclaim data
library ReclaimProofUtils {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Constant Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    uint256 internal constant MAX_JSON_LENGTH = 16_384;
    uint256 internal constant MAX_DEPTH = 16;
    uint256 internal constant DATE_MIN_YEAR = 1970; // the Unix epoch's year
    uint256 internal constant DATE_MAX_LENGTH = 17; // "September-30-9999", the longest valid text
    uint256 internal constant DATE_TAIL_LENGTH = 8; // "-DD-YYYY", what follows the month name
    uint256 internal constant ISO_DATE_LENGTH = 10; // "YYYY-MM-DD"
    uint256 internal constant MONTHS_PER_YEAR = 12;
    uint256 internal constant DAYS_PER_YEAR = 365;
    uint256 internal constant LEAP_YEARS_BEFORE_1970 = 477; // leap years in years 1 to 1969

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Field extraction                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:´*.´:•˚°.*°.˚:*.´+°.•*/
    /// @notice Returns a top-level string member of data; empty if it is missing or not a string
    /// @dev Reverts on malformed JSON, escaped keys, a duplicated target key, or excessive depth
    function extractTopLevelStringField(string memory data, string memory fieldName)
        internal
        pure
        returns (string memory)
    {
        bytes memory json = bytes(data);
        uint256 root = _root(json);
        (uint256 start, uint256 end) = _member(json, root, bytes(fieldName));
        return _stringValue(json, start, end);
    }

    /// @notice Returns a string member of a top-level object member; empty if either is missing or of the
    /// wrong type
    /// @dev Reverts as extractTopLevelStringField does
    function extractNestedStringField(string memory data, string memory objectName, string memory fieldName)
        internal
        pure
        returns (string memory)
    {
        bytes memory json = bytes(data);
        uint256 root = _root(json);
        (uint256 start, uint256 end) = _member(json, root, bytes(objectName));
        if (end == 0 || json[start] != "{") return "";
        (start, end) = _member(json, start, bytes(fieldName));
        return _stringValue(json, start, end);
    }

    /// @notice Returns whether a top-level responseMatches array holds a regex rule with a named rate
    /// capture
    /// @dev Checks the request's configuration, not whether the remote page reports a correct rate
    function hasRateExtraction(string memory data) internal pure returns (bool) {
        return hasNamedCapture(data, "rate");
    }

    /// @notice Returns whether a top-level responseMatches array holds a regex rule with a capture group of
    /// the given name
    /// @dev Checks the request's configuration, not whether the remote page reports the value
    function hasNamedCapture(string memory data, string memory name) internal pure returns (bool) {
        bytes memory json = bytes(data);
        bytes memory needle = abi.encodePacked("(?<", name, ">");
        uint256 root = _root(json);
        (uint256 start, uint256 end) = _member(json, root, bytes("responseMatches"));
        if (end == 0 || json[start] != "[") return false;
        uint256 cursor = _skip(json, start + 1);
        while (cursor < end && json[cursor] != "]") {
            if (json[cursor] == "{") {
                (uint256 typeStart, uint256 typeEnd) = _member(json, cursor, bytes("type"));
                (uint256 valueStart, uint256 valueEnd) = _member(json, cursor, bytes("value"));
                if (
                    keccak256(bytes(_stringValue(json, typeStart, typeEnd))) == keccak256("regex") && valueEnd != 0
                        && json[valueStart] == '"' && _contains(json, valueStart + 1, valueEnd - 1, needle)
                ) return true;
            }
            cursor = _skip(json, _value(json, cursor, 0));
            if (json[cursor] == ",") cursor = _skip(json, cursor + 1);
        }
        return false;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Source and rate                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @notice Returns whether value starts with prefix, byte for byte; false for an empty prefix
    function startsWith(string memory value, string memory prefix) internal pure returns (bool) {
        bytes memory a = bytes(value);
        bytes memory b = bytes(prefix);
        if (b.length == 0 || a.length < b.length) return false;
        for (uint256 i = 0; i < b.length; i++) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    /// @notice Returns whether prefix is an https URL prefix with a host, ending in a slash
    function validUrlPrefix(string memory prefix) internal pure returns (bool) {
        bytes memory url = bytes(prefix);
        if (url.length < 10 || !startsWith(prefix, "https://") || url[url.length - 1] != "/") return false;
        // No credentials, escapes, whitespace, query, or fragment in a source prefix.
        for (uint256 i = 8; i < url.length; i++) {
            if (
                uint8(url[i]) <= 0x20 || uint8(url[i]) >= 0x7f || url[i] == "@" || url[i] == 0x5c || url[i] == "?"
                    || url[i] == "#" || url[i] == "%"
            ) return false;
        }
        return url[8] != "/";
    }

    /// @notice Parses a positive decimal rate into WAD without rounding
    /// @dev A dot separates decimals; commas must group whole digits in threes. No sign or exponent, at
    /// most 18 decimals, and the result fits uint128. Reverts with ReclaimProofUtils__MalformedRate otherwise
    function parseRate(string memory text) internal pure returns (uint256 value) {
        bytes memory chars = bytes(text);
        require(chars.length != 0 && chars.length <= 64, Errors.ReclaimProofUtils__MalformedRate());
        uint256 group;
        uint256 decimals;
        bool comma;
        bool fraction;
        for (uint256 i = 0; i < chars.length; i++) {
            bytes1 c = chars[i];
            if (_digit(c)) {
                value = value * 10 + uint8(c) - 48;
                require(value <= type(uint128).max, Errors.ReclaimProofUtils__MalformedRate());
                if (fraction) decimals++;
                else group++;
            } else if (c == "," && !fraction) {
                require(group != 0 && (comma ? group == 3 : group <= 3), Errors.ReclaimProofUtils__MalformedRate());
                comma = true;
                group = 0;
            } else if (c == "." && !fraction) {
                require(group != 0 && (!comma || group == 3), Errors.ReclaimProofUtils__MalformedRate());
                fraction = true;
            } else {
                revert Errors.ReclaimProofUtils__MalformedRate();
            }
        }
        require(
            group != 0 && (!comma || group == 3) && (!fraction || decimals != 0) && decimals <= 18,
            Errors.ReclaimProofUtils__MalformedRate()
        );
        uint256 factor = 10 ** (18 - decimals);
        require(value != 0 && value <= type(uint128).max / factor, Errors.ReclaimProofUtils__MalformedRate());
        return value * factor;
    }

    /// @notice Parses a calendar date written as a full English month name, a two-digit day and a four-digit
    /// year, joined by dashes, into the Unix time of 00:00 UTC on that day
    /// @dev The text must match exactly, for example December-04-2026: a capitalised month name, a
    /// zero-padded day that exists in that month, and a year from 1970 to 9999. Reverts with
    /// ReclaimProofUtils__MalformedDate otherwise
    function parseMonthNameDate(string memory text) internal pure returns (uint256 timestamp) {
        bytes memory chars = bytes(text);
        require(chars.length <= DATE_MAX_LENGTH, Errors.ReclaimProofUtils__MalformedDate());
        // The month name runs to the first dash, and a fixed-width tail follows it.
        uint256 dash = 0;
        while (dash < chars.length && chars[dash] != "-") dash++;
        require(dash != 0 && dash + DATE_TAIL_LENGTH == chars.length, Errors.ReclaimProofUtils__MalformedDate());
        uint256 month = _monthNumber(_slice(chars, 0, dash));
        require(month != 0 && chars[dash + 3] == "-", Errors.ReclaimProofUtils__MalformedDate());
        require(_digit(chars[dash + 1]) && _digit(chars[dash + 2]), Errors.ReclaimProofUtils__MalformedDate());
        uint256 day = (uint8(chars[dash + 1]) - 48) * 10 + uint8(chars[dash + 2]) - 48;
        uint256 year;
        for (uint256 i = dash + 4; i < chars.length; i++) {
            require(_digit(chars[i]), Errors.ReclaimProofUtils__MalformedDate());
            year = year * 10 + uint8(chars[i]) - 48;
        }
        return _midnight(year, month, day);
    }

    /// @notice Parses an ISO calendar date, YYYY-MM-DD, into the Unix time of 00:00 UTC on that day
    /// @dev The date must end the text or be followed by a T or a space, and whatever follows that is not
    /// read, so 2026-12-04, 2026-12-05T00:00:00.000 and 2026-12-04 13:09:23.81406 all parse. The year runs
    /// from 1970 to 9999 and the day must exist in that month. Reverts with ReclaimProofUtils__MalformedDate
    /// otherwise
    function parseIsoDate(string memory text) internal pure returns (uint256 timestamp) {
        bytes memory chars = bytes(text);
        require(chars.length >= ISO_DATE_LENGTH, Errors.ReclaimProofUtils__MalformedDate());
        require(
            chars[4] == "-" && chars[7] == "-"
                && (chars.length == ISO_DATE_LENGTH || chars[ISO_DATE_LENGTH] == "T" || chars[ISO_DATE_LENGTH] == " "),
            Errors.ReclaimProofUtils__MalformedDate()
        );
        uint256 year = _digits(chars, 0, 4);
        uint256 month = _digits(chars, 5, 2);
        uint256 day = _digits(chars, 8, 2);
        require(month != 0 && month <= MONTHS_PER_YEAR, Errors.ReclaimProofUtils__MalformedDate());
        return _midnight(year, month, day);
    }

    /// @notice Parses a source's date text in the format its request declares
    /// @dev Reverts with ReclaimProofUtils__MalformedDate when the text does not match the format
    function parseDate(string memory text, DataTypes.SourceDateFormat format) internal pure returns (uint256) {
        return format == DataTypes.SourceDateFormat.IsoDate ? parseIsoDate(text) : parseMonthNameDate(text);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Private helpers                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    function _root(bytes memory json) private pure returns (uint256 start) {
        require(json.length != 0 && json.length <= MAX_JSON_LENGTH, Errors.ReclaimProofUtils__MalformedJson());
        start = _skip(json, 0);
        require(start < json.length && json[start] == "{", Errors.ReclaimProofUtils__MalformedJson());
        require(_skip(json, _value(json, start, 0)) == json.length, Errors.ReclaimProofUtils__MalformedJson());
    }

    function _member(bytes memory json, uint256 start, bytes memory key)
        private
        pure
        returns (uint256 valueStart, uint256 valueEnd)
    {
        uint256 cursor = _skip(json, start + 1);
        while (json[cursor] != "}") {
            uint256 keyEnd = _stringEnd(json, cursor, true);
            bool matches = keccak256(_slice(json, cursor + 1, keyEnd - 1)) == keccak256(key);
            uint256 next = _skip(json, _skip(json, keyEnd) + 1); // skips the colon _root already checked
            uint256 end = _value(json, next, 0);
            if (matches) {
                require(valueEnd == 0, Errors.ReclaimProofUtils__MalformedJson());
                valueStart = next;
                valueEnd = end;
            }
            cursor = _skip(json, end);
            if (json[cursor] == ",") cursor = _skip(json, cursor + 1);
        }
    }

    function _stringValue(bytes memory json, uint256 start, uint256 end) private pure returns (string memory) {
        if (end == 0 || json[start] != '"') return "";
        return string(_slice(json, start + 1, end - 1));
    }

    function _value(bytes memory json, uint256 cursor, uint256 depth) private pure returns (uint256) {
        require(cursor < json.length && depth <= MAX_DEPTH, Errors.ReclaimProofUtils__MalformedJson());
        bytes1 c = json[cursor];
        if (c == '"') return _stringEnd(json, cursor, false);
        if (c == "{" || c == "[") {
            bool object = c == "{";
            // forge-lint: disable-next-line(unsafe-typecast) , both string literals are exactly one byte, a compile-time fact
            bytes1 close = object ? bytes1("}") : bytes1("]");
            cursor = _skip(json, cursor + 1);
            require(cursor < json.length, Errors.ReclaimProofUtils__MalformedJson());
            if (json[cursor] == close) return cursor + 1;
            while (true) {
                if (object) {
                    cursor = _skip(json, _stringEnd(json, cursor, true));
                    require(cursor < json.length && json[cursor] == ":", Errors.ReclaimProofUtils__MalformedJson());
                    cursor = _skip(json, cursor + 1);
                }
                cursor = _skip(json, _value(json, cursor, depth + 1));
                require(cursor < json.length, Errors.ReclaimProofUtils__MalformedJson());
                if (json[cursor] == close) return cursor + 1;
                require(json[cursor] == ",", Errors.ReclaimProofUtils__MalformedJson());
                cursor = _skip(json, cursor + 1);
            }
        }
        if (c == "t") return _literal(json, cursor, bytes("true"));
        if (c == "f") return _literal(json, cursor, bytes("false"));
        if (c == "n") return _literal(json, cursor, bytes("null"));
        return _numberEnd(json, cursor);
    }

    function _stringEnd(bytes memory json, uint256 cursor, bool key) private pure returns (uint256) {
        require(cursor < json.length && json[cursor] == '"', Errors.ReclaimProofUtils__MalformedJson());
        cursor++;
        while (cursor < json.length) {
            bytes1 c = json[cursor++];
            if (c == '"') return cursor;
            require(uint8(c) >= 0x20, Errors.ReclaimProofUtils__MalformedJson());
            if (c == 0x5c) {
                // Reject escaped keys instead of allowing alternate spellings of a trusted field.
                require(!key && cursor < json.length, Errors.ReclaimProofUtils__MalformedJson());
                c = json[cursor++];
                if (c == "u") {
                    require(cursor + 4 <= json.length, Errors.ReclaimProofUtils__MalformedJson());
                    for (uint256 i = 0; i < 4; i++) {
                        bytes1 digit = json[cursor++];
                        require(
                            _digit(digit) || (digit >= "a" && digit <= "f") || (digit >= "A" && digit <= "F"),
                            Errors.ReclaimProofUtils__MalformedJson()
                        );
                    }
                } else {
                    require(
                        c == '"' || c == 0x5c || c == "/" || c == "b" || c == "f" || c == "n" || c == "r" || c == "t",
                        Errors.ReclaimProofUtils__MalformedJson()
                    );
                }
            }
        }
        revert Errors.ReclaimProofUtils__MalformedJson();
    }

    function _numberEnd(bytes memory json, uint256 cursor) private pure returns (uint256) {
        if (json[cursor] == "-") cursor++;
        require(cursor < json.length && _digit(json[cursor]), Errors.ReclaimProofUtils__MalformedJson());
        if (json[cursor++] != "0") {
            while (cursor < json.length && _digit(json[cursor])) cursor++;
        }
        if (cursor < json.length && json[cursor] == ".") {
            cursor++;
            require(cursor < json.length && _digit(json[cursor]), Errors.ReclaimProofUtils__MalformedJson());
            while (cursor < json.length && _digit(json[cursor])) cursor++;
        }
        if (cursor < json.length && (json[cursor] == "e" || json[cursor] == "E")) {
            cursor++;
            if (cursor < json.length && (json[cursor] == "+" || json[cursor] == "-")) cursor++;
            require(cursor < json.length && _digit(json[cursor]), Errors.ReclaimProofUtils__MalformedJson());
            while (cursor < json.length && _digit(json[cursor])) cursor++;
        }
        return cursor;
    }

    function _literal(bytes memory json, uint256 cursor, bytes memory word) private pure returns (uint256) {
        require(cursor + word.length <= json.length, Errors.ReclaimProofUtils__MalformedJson());
        for (uint256 i = 0; i < word.length; i++) {
            require(json[cursor + i] == word[i], Errors.ReclaimProofUtils__MalformedJson());
        }
        return cursor + word.length;
    }

    function _skip(bytes memory json, uint256 cursor) private pure returns (uint256) {
        while (
            cursor < json.length
                && (json[cursor] == 0x20 || json[cursor] == 0x09 || json[cursor] == 0x0a || json[cursor] == 0x0d)
        ) cursor++;
        return cursor;
    }

    function _slice(bytes memory json, uint256 start, uint256 end) private pure returns (bytes memory result) {
        result = new bytes(end - start);
        for (uint256 i = 0; i < result.length; i++) {
            result[i] = json[start + i];
        }
    }

    function _contains(bytes memory data, uint256 start, uint256 end, bytes memory needle) private pure returns (bool) {
        if (end - start < needle.length) return false;
        for (uint256 i = start; i + needle.length <= end; i++) {
            bool found = true;
            for (uint256 j = 0; j < needle.length; j++) {
                if (data[i + j] != needle[j]) {
                    found = false;
                    break;
                }
            }
            if (found) return true;
        }
        return false;
    }

    function _digit(bytes1 c) private pure returns (bool) {
        return c >= "0" && c <= "9";
    }

    function _monthNumber(bytes memory name) private pure returns (uint256) {
        bytes32 hash = keccak256(name);
        if (hash == keccak256("January")) return 1;
        if (hash == keccak256("February")) return 2;
        if (hash == keccak256("March")) return 3;
        if (hash == keccak256("April")) return 4;
        if (hash == keccak256("May")) return 5;
        if (hash == keccak256("June")) return 6;
        if (hash == keccak256("July")) return 7;
        if (hash == keccak256("August")) return 8;
        if (hash == keccak256("September")) return 9;
        if (hash == keccak256("October")) return 10;
        if (hash == keccak256("November")) return 11;
        if (hash == keccak256("December")) return 12;
        return 0;
    }

    /// @dev The decimal value of `length` digits of `chars` from `start`; reverts if any is not a digit.
    function _digits(bytes memory chars, uint256 start, uint256 length) private pure returns (uint256 value) {
        for (uint256 i = start; i < start + length; i++) {
            require(_digit(chars[i]), Errors.ReclaimProofUtils__MalformedDate());
            value = value * 10 + uint8(chars[i]) - 48;
        }
    }

    /// @dev Unix time of 00:00 UTC on a calendar day; reverts if the year or day is out of range.
    function _midnight(uint256 year, uint256 month, uint256 day) private pure returns (uint256) {
        require(year >= DATE_MIN_YEAR, Errors.ReclaimProofUtils__MalformedDate());
        bool leap = _isLeapYear(year);
        require(day != 0 && day <= _daysInMonth(month, leap), Errors.ReclaimProofUtils__MalformedDate());
        // Whole years since 1970 at 365 days, plus the leap days they held, plus the months and days
        // elapsed in this year.
        uint256 elapsed =
            DAYS_PER_YEAR * (year - DATE_MIN_YEAR) + _leapYearsThrough(year - 1) - LEAP_YEARS_BEFORE_1970 + day - 1;
        for (uint256 m = 1; m < month; m++) {
            elapsed += _daysInMonth(m, leap);
        }
        return elapsed * 1 days + 1; // MUTATION: one second past midnight
    }

    function _isLeapYear(uint256 year) private pure returns (bool) {
        return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    }

    /// @dev The number of leap years among years 1 to `year`.
    function _leapYearsThrough(uint256 year) private pure returns (uint256) {
        return year / 4 - year / 100 + year / 400;
    }

    function _daysInMonth(uint256 month, bool leap) private pure returns (uint256) {
        if (month == 2) return leap ? 29 : 28;
        return month == 4 || month == 6 || month == 9 || month == 11 ? 30 : 31;
    }
}
