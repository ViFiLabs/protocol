// Entry file for two transition rules at the Issuer's seed and at a venue deposit. Own file: each call's one start.

import "MetaVifi_variable_transitions.spec";
import "../setup/core/MetaVifi_solo.spec";
import "../setup/core/MetaVifi_cw3.spec";
import "../setup/core/MetaVifi_baseline_cuts.spec";
import "../setup/venues/MetaVifi_seed_and_venue_deposit_point_definitions.spec";

// The scene's setup word for word, then the start of the call the caller can make.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    mvSeedOrVenueDepositStart(e);
}

// The scene's vault value word for word, but for its two free figures, here the code's own at both starts.
override function libNavWadCVL(uint256 aU, bool atExitValue) returns uint256 {
    uint256 position;
    uint256 parked;
    uint256 owed;
    mvGenesisMarks(position, parked);
    mathint rest = 0;
    if (ghostMvCurrencyIdsLength != 0 && !ghostMvOneCurrencyTerminated) {
        if (atExitValue) {
            mathint assets = (ghostMvOneCurrencySU256 + ghostMvOneCurrencyHU256 + ghostMvOneCurrencyQU256)
                * USDC_TO_WAD_MV_CVL();
            rest = assets > to_mathint(owed) ? assets - owed : 0;
        } else {
            rest = (ghostMvOneCurrencyQU256 + ghostMvOneCurrencyHU256 + libHeadroomCVL()) * USDC_TO_WAD_MV_CVL()
                + position + parked;
        }
    }
    mathint total = aU * USDC_TO_WAD_MV_CVL() + rest;
    require(total <= max_uint256, "ASSERT: the library's checked arithmetic reverts on an overflow");
    return require_uint256(total);
}

// The pool hook's deposit word for word, then the seed's owner, legs and shares, which the scene leaves free.
override function ssAddLiquidityCVL(address h,address caller, BaseCustomAccounting.AddLiquidityParams params)
    returns int256
{
    ssOnlyCoreCVL(h, caller);
    address owner = ssSaltOwnerCVL(params.userInputSalt);
    mathint amount0 = params.amount0Desired;
    mathint amount1 = params.amount1Desired;
    require(amount0 <= SS_CVL_MAX_INT128() && amount1 <= SS_CVL_MAX_INT128(),
        "ASSERT: SafeCastOverflowedUintToInt on a leg");
    require(ghostSsCvlReserve0128[h] + amount0 <= max_uint128 && ghostSsCvlReserve1128[h] + amount1 <= max_uint128,
        "ASSERT: SafeCastOverflowedUintDowncast on a reserve");
    uint256 minted;
    mvSeedDeposit(owner, amount0, amount1, minted);
    mathint locked = ghostSsCvlTotalShares256[h] == 0 ? SS_CVL_MINIMUM_LIQUIDITY() : 0;
    require(ghostSsCvlTotalShares256[h] + locked + minted <= max_uint256
        && ghostSsCvlShares256[h][owner] + minted <= max_uint256,
        "ASSERT: checked share addition overflows");

    ssRecordOwnerCVL(h, owner);
    ghostSsCvlReserve0128[h] = ghostSsCvlReserve0128[h] + amount0;
    ghostSsCvlReserve1128[h] = ghostSsCvlReserve1128[h] + amount1;
    if (locked != 0) {
        ghostSsCvlShares256[h][0] = SS_CVL_MINIMUM_LIQUIDITY();
    }
    ghostSsCvlTotalShares256[h] = ghostSsCvlTotalShares256[h] + locked + minted;
    ghostSsCvlShares256[h][owner] = ghostSsCvlShares256[h][owner] + minted;

    // The core approved the hook for exactly the two legs; the hook pulls both in full.
    if (amount0 > 0) {
        require(transferFromERC20CVL(ghostSsCvlKeyCurrency0[h], h, caller, h, require_uint256(amount0)),
            "ASSERT: the first leg's pull succeeds");
    }
    if (amount1 > 0) {
        require(transferFromERC20CVL(ghostSsCvlKeyCurrency1[h], h, caller, h, require_uint256(amount1)),
            "ASSERT: the second leg's pull succeeds");
    }
    return require_int256(DELTA_WORD_BITOPS(0 - amount0, 0 - amount1));
}

// NOTE: The rules as written, at addLiquidity and deployIdle only, over the setup above; the rules' own run file
// takes any start and every other call.
use rule vtMvWiringIsSetOnce;
use rule vtMvRampNeverMoves;
