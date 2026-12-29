// Claimable rent stays within the rent book, its written-off part counted in. Own file: its own preserved blocks.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_rent_with_cut_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_valid_state_rent_funding_definitions.spec";

// MS-VS-10a: claimable rent never exceeds the whole rent book by over a unit per call made.
// NOTE: One wei per call is a debt re-base's rounding; the contraction door and the desk's forward fill are unchecked.
// NOTE: The whole rent book is the Beta book and the rent a loss wrote off. A loss moves rent from one to the other.
// UNSAFE: the calls that book a loss are cut, checked in the core's own scene; we lose a break inside them
invariant rentClaimsStayWithinTheRentBookWithItsCutAndTheDoorDrift(env e)
    MS_RENT_POTENTIAL() - MS_RENT_BOOK_WITH_CUT_SCALED() <= WAD_SS_CVL() * ghostMsRentDoorCalls
filtered { f -> !EXCLUDED_FUNCTION_MS(f) } {
    preserved constructor() with (env eC) {
        // The sum over every owner is its own value, which the per owner axiom does not pin at the start.
        require(SS_RENT_PENDING_SUM() == 0, "SAFE: the pending rent sum starts at 0 with its rows");
        require(MS_RENT_DEBT_SUM() == 0, "SAFE: the rent debt sum starts at 0 with its rows");
    }
    preserved with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMetaVifiLinkedssAMMHookInvariants(e);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
    preserved addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        with (env eFunc)
    {
        SETUP_MS(e, eFunc);
        requireMetaVifiLinkedssAMMHookInvariants(e);
        requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
    preserved requestRemoveLiquidity(bytes32 id, address owner, uint256 sharesOut) with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMetaVifiLinkedssAMMHookInvariants(e);
        requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
    preserved claimBook(bytes32 id, address owner) with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMetaVifiLinkedssAMMHookInvariants(e);
        requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
    preserved claimRent(bytes32 id, address holder) with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMetaVifiLinkedssAMMHookInvariants(e);
        requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
}
