// A Guarantor deposit through the core leaves eleven of the core's books as they were. Own file: by topic only.

import "MetaVifi_LinkedssAMMHook_valid_state.spec";
import "setup/MetaVifi_LinkedssAMMHook_properties_definitions.spec";

// A Guarantor deposit through the core, read on every book of the core; the scene reads its two legs elsewhere.

// --- high_level ---

// MS-HL-38: a deposit leaves eleven of the protocol's books as they were.
// NOTE: The books read: sU, zF, zR, hU, qU, bU, xR, aU, tU, aResU and rent.
rule hlMsDepositLeavesTheCoresBooksUnchanged(env e, bytes32 id, address owner, uint256 ftAmount,
    uint256 fiatAmount, uint256 minShares)
{
    setupMetaVifiLinkedssAMMHookValidState(e);

    mathint escrowBefore = ghostMvOneCurrencySU256;
    mathint parkedFtBefore = ghostMvOneCurrencyZF256;
    mathint parkedRtBefore = ghostMvOneCurrencyZR256;
    mathint hubBefore = ghostMvOneCurrencyHU256;
    mathint vaultFeesBefore = ghostMvOneCurrencyQU256;
    mathint betaBefore = ghostMvOneCurrencyBU256;
    mathint positionBefore = ghostMvOneCurrencyXR256;
    mathint floatBefore = ghostMvAU256;
    mathint purseBefore = ghostMvTU256;
    mathint reservedBefore = ghostMvAResU256;
    mathint indexBefore = ghostMvOneRentPerShare256;

    _MetaVifi.addLiquidity(e, id, owner, ftAmount, fiatAmount, minShares);

    assert(ghostMvOneCurrencySU256 == escrowBefore && ghostMvOneCurrencyZF256 == parkedFtBefore
        && ghostMvOneCurrencyZR256 == parkedRtBefore && ghostMvOneCurrencyHU256 == hubBefore
        && ghostMvOneCurrencyQU256 == vaultFeesBefore && ghostMvOneCurrencyBU256 == betaBefore
        && ghostMvOneCurrencyXR256 == positionBefore && ghostMvAU256 == floatBefore && ghostMvTU256 == purseBefore
        && ghostMvAResU256 == reservedBefore && ghostMvOneRentPerShare256 == indexBefore,
        "a Guarantor deposit moves no book of the core, only its theta clock");
}
