// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {TouchedCurrencies} from "src/libraries/TouchedCurrencies.sol";

/// @notice Unit suite for the transient touched set. Direct internal calls:
/// transient state lives for the test call's transaction, which is exactly
/// one session here.
contract TouchedCurrenciesTest is Test {
    function test_add_appendsAndCounts() public {
        TouchedCurrencies.add("A");
        TouchedCurrencies.add("B");
        assertEq(TouchedCurrencies.count(), 2);
        assertEq(TouchedCurrencies.at(0), bytes32("A"));
        assertEq(TouchedCurrencies.at(1), bytes32("B"));
    }

    function test_add_dedupes() public {
        TouchedCurrencies.add("A");
        TouchedCurrencies.add("A");
        assertEq(TouchedCurrencies.count(), 1);
    }

    function test_clear_emptiesAndReArms() public {
        TouchedCurrencies.add("A");
        TouchedCurrencies.clear();
        assertEq(TouchedCurrencies.count(), 0);
        // after clear the dedup flag must re-arm: A is addable again
        TouchedCurrencies.add("A");
        assertEq(TouchedCurrencies.count(), 1);
        assertEq(TouchedCurrencies.at(0), bytes32("A"));
    }

    function test_fuzz_add_dedupSetSemantics(bytes32[8] memory ccys) public {
        uint256 expected = 0;
        for (uint256 i = 0; i < 8; i++) {
            bool seen = false;
            for (uint256 j = 0; j < i; j++) {
                if (ccys[j] == ccys[i]) seen = true;
            }
            if (!seen) expected++;
            TouchedCurrencies.add(ccys[i]);
        }
        assertEq(TouchedCurrencies.count(), expected, "set semantics");
    }
}
