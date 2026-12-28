// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {WaterfallLibNavExitHarness} from "./WaterfallLibNavExitHarness.sol";

// The exit arm's nav harness plus two writes of a currency's books, so a rule reads nav before and after one book
// moves. A subclass, so the nav slice's own scenes gain no door.
contract WaterfallLibNavExitBooksHarness is WaterfallLibNavExitHarness {
    // Writes the Guarantors' rent book of any currency.
    function setRentBook(bytes32 id, uint256 bU) external {
        currencies[id].bU = bU;
    }

    // Writes every dollar book and both parked books of a terminated currency; a live one is refused.
    function setTerminatedBooks(bytes32 id, uint256 sU, uint256 hU, uint256 qU, uint256 bU, uint256 zF, uint256 zR)
        external
    {
        require(currencies[id].terminated);
        currencies[id].sU = sU;
        currencies[id].hU = hU;
        currencies[id].qU = qU;
        currencies[id].bU = bU;
        currencies[id].zF = zF;
        currencies[id].zR = zR;
    }
}
