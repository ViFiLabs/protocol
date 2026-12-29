// The rent book of the MetaVifi LinkedssAMMHook scene with the part a loss wrote off counted in, for the four specs
// that import this file.

import "../../MetaVifi/setup/currency/MetaVifi_currency_single_cut_books.spec";
import "MetaVifi_LinkedssAMMHook_variable_transitions_definitions.spec";

// The Beta book and the written-off rent together, USDC 6 dp taken to WAD dollars and then by WAD once more, the scale
// the claimable rent is summed in.
definition MS_RENT_BOOK_WITH_CUT_SCALED() returns mathint = MV_ONE_RENT_WITH_CUT() * 10^12 * WAD_SS_CVL();
