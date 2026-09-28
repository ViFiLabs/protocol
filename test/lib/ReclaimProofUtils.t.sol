// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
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

    function hasRateExtraction(string memory input) external pure returns (bool) {
        return ReclaimProofUtils.hasRateExtraction(input);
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
}
