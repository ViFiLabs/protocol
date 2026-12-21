// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
import {DateText} from "test/utils/DateText.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

contract ReclaimProofUtilsHarness {
    function top(string memory input, string memory field) external pure returns (string memory) {
        return ReclaimProofUtils.extractTopLevelStringField(input, field);
    }

    function nested(string memory input, string memory objectName, string memory field)
        external
        pure
        returns (string memory)
    {
        return ReclaimProofUtils.extractNestedStringField(input, objectName, field);
    }

    function rate(string memory input) external pure returns (uint256) {
        return ReclaimProofUtils.parseRate(input);
    }

    function date(string memory input) external pure returns (uint256) {
        return ReclaimProofUtils.parseMonthNameDate(input);
    }

    function isoDate(string memory input) external pure returns (uint256) {
        return ReclaimProofUtils.parseIsoDate(input);
    }

    function dateIn(string memory input, DataTypes.SourceDateFormat format) external pure returns (uint256) {
        return ReclaimProofUtils.parseDate(input, format);
    }

    function hasRateExtraction(string memory input) external pure returns (bool) {
        return ReclaimProofUtils.hasRateExtraction(input);
    }

    function hasNamedCapture(string memory input, string memory name) external pure returns (bool) {
        return ReclaimProofUtils.hasNamedCapture(input, name);
    }

    function url(string memory input) external pure returns (bool) {
        return ReclaimProofUtils.validUrlPrefix(input);
    }

    function prefix(string memory input, string memory start) external pure returns (bool) {
        return ReclaimProofUtils.startsWith(input, start);
    }
}

contract ReclaimProofUtilsTest is Test {
    ReclaimProofUtilsHarness internal parser;

    function setUp() public {
        parser = new ReclaimProofUtilsHarness();
    }

    function test_extract_ignoresNestedAndSiblingDecoys() public view {
        assertEq(
            parser.top('{"decoy":{"url":"https://trusted.test/"},"url":"https://other.test/"}', "url"),
            "https://other.test/"
        );
        assertEq(
            parser.nested(
                '{"rate":"999","nested":{"extractedParameters":{"rate":"999"}},"extractedParameters":{"other":{"rate":"888"},"rate":"100"}}',
                "extractedParameters",
                "rate"
            ),
            "100"
        );
        assertEq(parser.top("{}", "url"), "");
        assertEq(parser.nested("{}", "extractedParameters", "rate"), "");
        assertEq(parser.nested('{"extractedParameters":[]}', "extractedParameters", "rate"), "");
        assertEq(parser.top('{"url":4}', "url"), "");
    }

    function test_extract_acceptsCompleteJsonGrammar() public view {
        string memory input =
            ' \n {"flags":[true,false,null,-1.25e+3,2E-2,0,[],{}],"note":"quote: \\" brace } \\u0041","extractedParameters":{"rate":"42.25"}} \r\t';
        assertEq(parser.nested(input, "extractedParameters", "rate"), "42.25");
    }

    function test_extract_rejectsAmbiguousAndMalformedJson() public {
        string[18] memory inputs = [
            '{"url":"a","url":"b"}',
            '{"url":"a","u\\u0072l":"b"}',
            '{"url":"a"} {"url":"b"}',
            '[{"url":"a"}]',
            '{"url":"a"',
            '{"url":"a",}',
            '{"url":"a" "other":1}',
            '{"url":"a","other":[1,]}',
            '{"url":"a","other":01}',
            '{"url":"a","other":1.}',
            '{"url":"a","other":1e}',
            '{"url":"a","other":-}',
            '{"url":"a","other":tru}',
            '{"url":"a","other":"\\x"}',
            '{"url":"a","other":"\\uZZZZ"}',
            '{"url":"a","other":"\\u00"}',
            '{"url":"a","other":"\n"}',
            ""
        ];
        for (uint256 i = 0; i < inputs.length; i++) {
            vm.expectRevert(Errors.ReclaimProofUtils__MalformedJson.selector);
            parser.top(inputs[i], "url");
        }
        vm.expectRevert(Errors.ReclaimProofUtils__MalformedJson.selector);
        parser.nested(
            '{"extractedParameters":{"rate":"100"},"extractedParameters":{"rate":"200"}}', "extractedParameters", "rate"
        );
        vm.expectRevert(Errors.ReclaimProofUtils__MalformedJson.selector);
        parser.nested('{"extractedParameters":{"rate":"100","rate":"200"}}', "extractedParameters", "rate");
    }

    function test_extract_boundsInputAndDepth() public {
        vm.expectRevert(Errors.ReclaimProofUtils__MalformedJson.selector);
        parser.top(string(new bytes(16_385)), "url");
        string memory nested = "0";
        for (uint256 i = 0; i < 17; i++) {
            nested = string.concat("[", nested, "]");
        }
        vm.expectRevert(Errors.ReclaimProofUtils__MalformedJson.selector);
        parser.top(string.concat('{"data":', nested, "}"), "url");
    }

    function test_hasRateExtraction_checksDirectRegexRule() public view {
        assertTrue(
            parser.hasRateExtraction(
                '{"responseMatches":[{"type":"contains","value":"not a capture"},{"type":"regex","value":"USD/KES: (?<rate>[0-9.,]+)"}]}'
            )
        );
        assertFalse(parser.hasRateExtraction('{"responseMatches":[]}'));
        assertFalse(parser.hasRateExtraction('{"decoy":{"responseMatches":[{"type":"regex","value":"(?<rate>.*)"}]}}'));
        assertFalse(parser.hasRateExtraction('{"responseMatches":[{"type":"contains","value":"(?<rate>.*)"}]}'));
        assertFalse(parser.hasRateExtraction('{"responseMatches":[{"type":"regex","value":"(?<price>.*)"}]}'));
    }

    function test_parseRate_acceptsExactDecimalsAndThousands() public view {
        assertEq(parser.rate("1"), 1e18);
        assertEq(parser.rate("1,250.50"), 1_250.5e18);
        assertEq(parser.rate("1,234,567.000000000000000001"), 1_234_567e18 + 1);
        assertEq(parser.rate("0.000000000000000001"), 1);
        assertEq(parser.rate("340282366920938463463.374607431768211455"), type(uint128).max);
    }

    function test_parseRate_rejectsAmbiguousNumbersAndOverflow() public {
        string[19] memory bad = [
            "",
            "0",
            ".1",
            "1.",
            "1,",
            "12,34",
            "1234,567",
            "1,234,56",
            "1.2,3",
            "1..2",
            "-1",
            "+1",
            "1e2",
            " 1",
            "1 ",
            "0.0000000000000000001",
            "340282366920938463463.374607431768211456",
            "99999999999999999999999999999999999999999999999999999999",
            "1,2,3"
        ];
        for (uint256 i = 0; i < bad.length; i++) {
            vm.expectRevert(Errors.ReclaimProofUtils__MalformedRate.selector);
            parser.rate(bad[i]);
        }
    }

    function test_fuzz_parseRate_matchesIndependentIntegerScaling(uint96 whole, uint32 fraction) public view {
        whole = uint96(bound(whole, 1, 1e15));
        fraction = uint32(bound(fraction, 0, 999_999));
        // Six fractional digits, independently constructed from a fixed decimal base.
        string memory fractionText = vm.toString(uint256(fraction) + 1_000_000);
        bytes memory part = bytes(fractionText);
        bytes memory digits = new bytes(6);
        for (uint256 i = 0; i < 6; i++) {
            digits[i] = part[i + 1];
        }
        assertEq(
            parser.rate(string.concat(vm.toString(whole), ".", string(digits))),
            uint256(whole) * 1e18 + uint256(fraction) * 1e12
        );
    }

    function test_fuzz_extract_neverPanics(bytes memory input) public {
        try parser.nested(string(input), "extractedParameters", "rate") returns (string memory) {}
        catch (bytes memory reason) {
            assertEq(bytes4(reason), Errors.ReclaimProofUtils__MalformedJson.selector);
        }
    }

    function test_url_checksPrefixBoundaries() public view {
        assertTrue(parser.url("https://bank.test/fx/"));
        assertFalse(parser.url("https://"));
        assertFalse(parser.url("http://bank.test/"));
        assertFalse(parser.url("https://bank.test"));
        assertFalse(parser.url("https://bank.test@evil.test/"));
        assertFalse(parser.url("https://bank.test/#/"));
        assertFalse(parser.url("https:///"));
        assertFalse(parser.prefix("https://bank.test.evil/", "https://bank.test/"));
        assertFalse(parser.prefix("https://bank.test", "https://bank.test/"));
        assertFalse(parser.prefix("x", ""));
        assertTrue(parser.prefix("https://bank.test/fx", "https://bank.test/"));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Observation date                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    uint256 internal constant LAST_EPOCH_DAY = 2_932_896; // 9999-12-31

    /// @dev Reference times from `date -u`, not from the parser.
    function test_parseMonthNameDate_matchesReferenceTimes() public view {
        assertEq(parser.date("January-01-1970"), 0);
        assertEq(parser.date("February-29-1972"), 68_169_600);
        assertEq(parser.date("December-31-1999"), 946_598_400);
        assertEq(parser.date("February-29-2000"), 951_782_400);
        assertEq(parser.date("March-01-2000"), 951_868_800);
        assertEq(parser.date("February-29-2024"), 1_709_164_800);
        assertEq(parser.date("April-02-2026"), 1_775_088_000);
        assertEq(parser.date("April-07-2026"), 1_775_520_000);
        assertEq(parser.date("December-04-2026"), 1_796_342_400);
        assertEq(parser.date("March-01-2100"), 4_107_542_400);
        assertEq(parser.date("December-31-9999"), 253_402_214_400);
    }

    function test_parseMonthNameDate_readsEveryMonthName() public view {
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
        uint256[12] memory lengths = [uint256(31), 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
        uint256 previousFirst = parser.date("January-01-2026") - 1 days;
        for (uint256 i = 0; i < 12; i++) {
            uint256 first = parser.date(string.concat(names[i], "-01-2026"));
            assertEq(first, previousFirst + 1 days, "months follow one another");
            uint256 last = parser.date(string.concat(names[i], "-", vm.toString(lengths[i]), "-2026"));
            assertEq(last, first + (lengths[i] - 1) * 1 days);
            previousFirst = last;
        }
        assertEq(previousFirst, parser.date("December-31-2026"));
    }

    function test_parseMonthNameDate_refusesMalformedText() public {
        string[40] memory bad = [
            "",
            "-",
            "December",
            "December-04",
            "December-04-",
            "December-04-2026 ",
            " December-04-2026",
            "December-04-2026\n",
            "December-4-2026",
            "December-004-2026",
            "December-04-26",
            "December-04-20266",
            "December-00-2026",
            "December-32-2026",
            "December-31-1969",
            "December-31-0001",
            "April-31-2026",
            "June-31-2026",
            "September-31-2026",
            "November-31-2026",
            "February-30-2024",
            "February-29-2025",
            "February-29-2100",
            "december-04-2026",
            "DECEMBER-04-2026",
            "Dec-04-2026",
            "Decembe-04-2026",
            "Decembers-04-2026",
            "Sept-04-2026",
            "2026-12-04",
            "04-12-2026",
            "December 04 2026",
            "December/04/2026",
            "December-04/2026",
            "December-0a-2026",
            "December-04-20x6",
            "December--4-2026",
            "-December-04-2026",
            "December-04-2026-",
            "Decemb\x00r-04-2026"
        ];
        for (uint256 i = 0; i < bad.length; i++) {
            vm.expectRevert(Errors.ReclaimProofUtils__MalformedDate.selector);
            parser.date(bad[i]);
        }
    }

    /// @dev Every day from 1970 to 9999 reads back as the 00:00 UTC of the day the independent calendar wrote.
    function test_fuzz_parseMonthNameDate_roundTripsEveryDay(uint256 epochDay) public view {
        epochDay = bound(epochDay, 0, LAST_EPOCH_DAY);
        assertEq(parser.date(DateText.formatDay(epochDay)), epochDay * 1 days);
    }

    /// @dev Consecutive days differ by exactly one day, across every month and year end.
    function test_fuzz_parseMonthNameDate_isStrictlyIncreasingByOneDay(uint256 epochDay) public view {
        epochDay = bound(epochDay, 0, LAST_EPOCH_DAY - 1);
        assertEq(parser.date(DateText.formatDay(epochDay + 1)) - parser.date(DateText.formatDay(epochDay)), 1 days);
    }

    /// @dev One byte of a valid date replaced by any byte: the parser either refuses it with the date error
    /// or reads a text the calendar writes back identically, so it accepts nothing but the canonical form.
    function test_fuzz_parseMonthNameDate_acceptsOnlyTheCanonicalText(uint256 epochDay, uint256 position, uint8 value)
        public
        view
    {
        bytes memory text = bytes(DateText.formatDay(bound(epochDay, 0, LAST_EPOCH_DAY)));
        text[bound(position, 0, text.length - 1)] = bytes1(value);
        try parser.date(string(text)) returns (uint256 parsed) {
            assertEq(DateText.format(parsed), string(text));
        } catch (bytes memory reason) {
            assertEq(bytes4(reason), Errors.ReclaimProofUtils__MalformedDate.selector);
        }
    }

    /// @dev Arbitrary bytes: the same two outcomes.
    function test_fuzz_parseMonthNameDate_neverReadsArbitraryBytes(bytes memory input) public view {
        try parser.date(string(input)) returns (uint256 parsed) {
            assertEq(DateText.format(parsed), string(input));
        } catch (bytes memory reason) {
            assertEq(bytes4(reason), Errors.ReclaimProofUtils__MalformedDate.selector);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      ISO observation date                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The three shapes the sources print, with reference times from `date -u`, not from the parser.
    function test_parseIsoDate_readsTheSourceShapes() public view {
        assertEq(parser.isoDate("2026-12-04"), 1_796_342_400);
        assertEq(parser.isoDate("2026-12-05T00:00:00.000"), 1_796_428_800);
        assertEq(parser.isoDate("2026-12-04 13:09:23.81406"), 1_796_342_400);
        assertEq(parser.isoDate("1970-01-01"), 0);
        assertEq(parser.isoDate("2024-02-29"), 1_709_164_800);
        assertEq(parser.isoDate("2000-02-29"), 951_782_400);
        assertEq(parser.isoDate("9999-12-31"), 253_402_214_400);
    }

    /// @dev Whatever follows a T or a space is not read, and the date is the same with or without it.
    function test_parseIsoDate_ignoresTheTimePart() public view {
        uint256 day = parser.isoDate("2026-12-04");
        assertEq(parser.isoDate("2026-12-04T"), day);
        assertEq(parser.isoDate("2026-12-04 "), day);
        assertEq(parser.isoDate("2026-12-04T23:59:59Z"), day);
        assertEq(parser.isoDate("2026-12-04 not a time"), day);
    }

    function test_parseIsoDate_refusesMalformedText() public {
        string[34] memory bad = [
            "",
            "2026",
            "2026-12",
            "2026-12-0",
            "2026-1-04",
            "26-12-04",
            "2026/12/04",
            "2026.12.04",
            "20261204",
            "2026-12-04x",
            "2026-12-044",
            "2026-12-04-",
            "2026-12-04\n",
            "2026-12-04\nT",
            " 2026-12-04",
            "2026-12-00",
            "2026-12-32",
            "2026-00-10",
            "2026-13-01",
            "2026-1a-01",
            "2026-12-0a",
            "20x6-12-04",
            "1969-12-31",
            "0001-01-01",
            "2026-04-31",
            "2026-06-31",
            "2026-09-31",
            "2026-11-31",
            "2024-02-30",
            "2025-02-29",
            "2100-02-29",
            "December-04-2026",
            "04-12-2026",
            "2026-12\x0004"
        ];
        for (uint256 i = 0; i < bad.length; i++) {
            vm.expectRevert(Errors.ReclaimProofUtils__MalformedDate.selector);
            parser.isoDate(bad[i]);
        }
    }

    /// @dev Each format reads only its own text.
    function test_parseDate_readsOnlyTheDeclaredFormat() public {
        assertEq(parser.dateIn("December-04-2026", DataTypes.SourceDateFormat.MonthNameDayYear), 1_796_342_400);
        assertEq(parser.dateIn("2026-12-04", DataTypes.SourceDateFormat.IsoDate), 1_796_342_400);
        vm.expectRevert(Errors.ReclaimProofUtils__MalformedDate.selector);
        parser.dateIn("2026-12-04", DataTypes.SourceDateFormat.MonthNameDayYear);
        vm.expectRevert(Errors.ReclaimProofUtils__MalformedDate.selector);
        parser.dateIn("December-04-2026", DataTypes.SourceDateFormat.IsoDate);
    }

    /// @dev Every day from 1970 to 9999 reads back as the 00:00 UTC of the day the independent calendar wrote,
    /// with and without a time part.
    function test_fuzz_parseIsoDate_roundTripsEveryDay(uint256 epochDay) public view {
        epochDay = bound(epochDay, 0, LAST_EPOCH_DAY);
        string memory text = DateText.formatIsoDay(epochDay);
        assertEq(parser.isoDate(text), epochDay * 1 days);
        assertEq(parser.isoDate(string.concat(text, "T01:02:03.004")), epochDay * 1 days);
        assertEq(parser.isoDate(string.concat(text, " 01:02:03.004")), epochDay * 1 days);
    }

    /// @dev Both readers agree on every day, so a currency's format never changes which day a print names.
    function test_fuzz_parseDate_formatsAgreeOnEveryDay(uint256 epochDay) public view {
        epochDay = bound(epochDay, 0, LAST_EPOCH_DAY);
        assertEq(
            parser.dateIn(DateText.formatDay(epochDay), DataTypes.SourceDateFormat.MonthNameDayYear),
            parser.dateIn(DateText.formatIsoDay(epochDay), DataTypes.SourceDateFormat.IsoDate)
        );
    }

    /// @dev One byte of a valid ISO date replaced by any byte: the parser either refuses it with the date
    /// error or reads a day the calendar writes back as the text's own first ten bytes, so it accepts only
    /// the canonical date, followed by nothing, a T or a space.
    function test_fuzz_parseIsoDate_acceptsOnlyTheCanonicalDate(uint256 epochDay, uint256 position, uint8 value)
        public
        view
    {
        bytes memory text = bytes(DateText.formatIsoDay(bound(epochDay, 0, LAST_EPOCH_DAY)));
        text[bound(position, 0, text.length - 1)] = bytes1(value);
        try parser.isoDate(string(text)) returns (uint256 parsed) {
            assertEq(DateText.formatIso(parsed), string(text));
        } catch (bytes memory reason) {
            assertEq(bytes4(reason), Errors.ReclaimProofUtils__MalformedDate.selector);
        }
    }

    /// @dev Arbitrary bytes: a read day is one whose canonical date is the text's first ten bytes, and the
    /// text ends there or continues with a T or a space; anything else is the date error.
    function test_fuzz_parseIsoDate_neverReadsArbitraryBytes(bytes memory input) public view {
        try parser.isoDate(string(input)) returns (uint256 parsed) {
            bytes memory canonical = bytes(DateText.formatIso(parsed));
            assertGe(input.length, 10);
            for (uint256 i = 0; i < 10; i++) {
                assertEq(input[i], canonical[i]);
            }
            if (input.length > 10) assertTrue(input[10] == "T" || input[10] == " ");
        } catch (bytes memory reason) {
            assertEq(bytes4(reason), Errors.ReclaimProofUtils__MalformedDate.selector);
        }
    }

    /// @dev The deploy seam's check for a named capture finds the date next to the rate, in one rule or two,
    /// and only in a direct regex rule.
    function test_hasNamedCapture_checksDirectRegexRules() public view {
        assertTrue(
            parser.hasNamedCapture(
                '{"responseMatches":[{"type":"regex","value":"(?<date>[0-9-]+) (?<rate>[0-9.]+)"}]}', "date"
            )
        );
        assertTrue(
            parser.hasNamedCapture(
                '{"responseMatches":[{"type":"regex","value":"(?<rate>[0-9.]+)"},{"type":"regex","value":"(?<date>[0-9-]+)"}]}',
                "date"
            )
        );
        assertFalse(parser.hasNamedCapture('{"responseMatches":[{"type":"regex","value":"(?<rate>.*)"}]}', "date"));
        assertFalse(parser.hasNamedCapture('{"responseMatches":[{"type":"regex","value":"(?<dated>.*)"}]}', "date"));
        assertFalse(parser.hasNamedCapture('{"responseMatches":[{"type":"regex","value":"(date)"}]}', "date"));
        assertFalse(parser.hasNamedCapture('{"responseMatches":[{"type":"contains","value":"(?<date>.*)"}]}', "date"));
        assertFalse(
            parser.hasNamedCapture('{"decoy":{"responseMatches":[{"type":"regex","value":"(?<date>.*)"}]}}', "date")
        );
        assertFalse(parser.hasNamedCapture('{"responseMatches":[]}', "date"));
    }

    /// @dev A proof context that uses every part of the grammar the parser reads: nested objects and arrays, all
    /// three literals, a signed fraction with an exponent, an escape and a four digit escape inside a string, and
    /// whitespace of each kind between tokens. It ends on its closing brace, so no proper prefix of it is a document
    function _fullGrammarContext() internal pure returns (string memory) {
        return string.concat(
            '{ "flags":[true,false,null,-1.25e+3,2E-2,0,[],{}],\t"note":"quote: \\" slash \\/ \\u0041 end",',
            '\n"nested":{"inner":{"deep":[1,{"k":"v"}]}},\r"url":"https://api.test/rates",',
            '"extractedParameters":{"rate":"1530.25","date":"2026-12-04"}}'
        );
    }

    /// @dev Every proper prefix of a valid proof context is refused with the one named error: a document cut at any
    /// offset, inside a key, a string, an escape, a number, a literal or between tokens, never reads a field and never
    /// panics on an index past its end
    function test_truncation_everyPrefixOfAValidProofIsRefusedByName() public view {
        bytes memory full = bytes(_fullGrammarContext());
        assertEq(parser.top(string(full), "url"), "https://api.test/rates", "the whole document parses");
        assertEq(parser.nested(string(full), "extractedParameters", "rate"), "1530.25");
        for (uint256 cut = 0; cut < full.length; cut++) {
            bytes memory prefix = new bytes(cut);
            for (uint256 i = 0; i < cut; i++) {
                prefix[i] = full[i];
            }
            try parser.top(string(prefix), "url") returns (string memory) {
                revert("a prefix of the document was read by the top-level reader");
            } catch (bytes memory reason) {
                assertEq(reason, abi.encodeWithSelector(Errors.ReclaimProofUtils__MalformedJson.selector), "top");
            }
            try parser.nested(string(prefix), "extractedParameters", "rate") returns (string memory) {
                revert("a prefix of the document was read by the nested reader");
            } catch (bytes memory reason) {
                assertEq(reason, abi.encodeWithSelector(Errors.ReclaimProofUtils__MalformedJson.selector), "nested");
            }
        }
    }

    /// @dev One byte of a valid proof context replaced by any byte, and the document cut at any offset: either reader
    /// returns a field or refuses with the named error, and never panics
    function test_fuzz_mutatedProof_isReadOrRefusedByName(uint256 position, uint8 value, uint256 cut) public view {
        bytes memory doc = bytes(_fullGrammarContext());
        doc[bound(position, 0, doc.length - 1)] = bytes1(value);
        bytes memory input = new bytes(bound(cut, 1, doc.length));
        for (uint256 i = 0; i < input.length; i++) {
            input[i] = doc[i];
        }
        _readsOrRefusesByName(input);
    }

    function _readsOrRefusesByName(bytes memory input) internal view {
        try parser.top(string(input), "url") returns (string memory) {}
        catch (bytes memory reason) {
            assertEq(reason, abi.encodeWithSelector(Errors.ReclaimProofUtils__MalformedJson.selector), "top");
        }
        try parser.nested(string(input), "extractedParameters", "rate") returns (string memory) {}
        catch (bytes memory reason) {
            assertEq(reason, abi.encodeWithSelector(Errors.ReclaimProofUtils__MalformedJson.selector), "nested");
        }
    }
}
