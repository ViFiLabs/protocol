// The rent live Guarantors can claim never exceeds the Beta book by more than one unit per call made. Own file: its own definitions.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_variable_transitions_definitions.spec";
import "setup/MetaVifi_LinkedssAMMHook_valid_state_rent_funding_definitions.spec";

// MS-VS-10: the rent live Guarantors can claim never exceeds the Beta book by more than one unit per call made.
// NOTE: One wei per call is a debt re-base's rounding; the contraction door and the desk's forward fill are unchecked.
invariant rentClaimsStayWithinTheBetaBookAndTheDoorDrift(env e)
    MS_RENT_POTENTIAL() - MS_RENT_BOOK_SCALED() <= WAD_SS_CVL() * ghostMsRentDoorCalls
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
        requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e, owner);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
    preserved requestRemoveLiquidity(bytes32 id, address owner, uint256 sharesOut) with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMetaVifiLinkedssAMMHookInvariants(e);
        requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e, owner);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
    preserved claimBook(bytes32 id, address owner) with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMetaVifiLinkedssAMMHookInvariants(e);
        requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e, owner);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
    preserved claimRent(bytes32 id, address holder) with (env eFunc) {
        SETUP_MS(e, eFunc);
        requireMetaVifiLinkedssAMMHookInvariants(e);
        requireInvariant rentDebtWithinEarnedAtTheCoreIndex(e, holder);
        ghostMsRentDoorCalls = ghostMsRentDoorCalls + 1;
    }
}
