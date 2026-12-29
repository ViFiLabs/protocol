// Entry file for the float and the leg records at a contraction that pays 998 USDC. Own file: that start.

import "MetaVifi_usdc_doors_swaps.spec";
import "../setup/currency/MetaVifi_refused_redeemers_point_definitions.spec";
import "../setup/core/MetaVifi_real_unread_limits_definitions.spec";

// The rules' own file, word for word: the token model's mint with its record.
override function mintSplitLegCVL(address leg, address caller, address to, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core mints");
    require(mintERC20CVL(leg, to, amount), "ASSERT: the leg's mint succeeds");
    ghostLegForeignMint = ghostLegForeignMint || to != caller;
}

// The rules' own file, word for word: the token model's burn with its record.
override function burnSplitLegCVL(address leg, address caller, address from, uint256 amount) {
    require(caller == ghostSplitLegMetaVifi[leg], "ASSERT: NotMetaVifi, only the leg's core burns");
    require(burnERC20CVL(leg, from, amount), "ASSERT: the leg's burn succeeds");
    ghostLegForeignBurn = ghostLegForeignBurn || from != caller;
}

// SCOPE: the venue's value after it lost half of its 405,000 USDC, the same at every read
override function libWaterfallVenueValueCVL() returns uint256 {
    return 202500000000;
}

// PROVER: the same integer as the shared mulDivRoundingCVL, bracketed by products instead of / and %
override function mulDivRoundingCVL(mathint numerator, mathint multiplier, mathint denominator, bool roundingUp)
    returns uint256
{
    ghostMathHits = ghostMathHits + 1;
    if (denominator == 0) {
        revert("mulDiv divides by zero");
    }
    mathint product = numerator * multiplier;
    // the quotient past 256 bits reverts, as the library does
    if (roundingUp ? product > max_uint256 * denominator : product >= (max_uint256 + 1) * denominator) {
        revert("mulDiv overflows 256 bits");
    }
    uint256 result;
    require(roundingUp
        ? (result * denominator >= product && (result - 1) * denominator < product)
        : (result * denominator <= product && (result + 1) * denominator > product),
        "SAFE: binds the quotient, the one integer the two products bracket");
    return result;
}

// The scene's setup word for word, then the refused redeemers' start: one venue that lost half its deposit, not marked
// yet, and a holder of NGN's fiat tokens about to exit. That start's own setup calls this one, so its calls stand here.
override function SETUP_MV(env e, env eFunc) {
    requireSameEnv(e, eFunc);
    setupMetaVifi(e);
    setupMetaVifiCurrencyMode();
    setupMetaVifiNeighbours();
    address pm = _MetaVifi.poolManager();
    address usdc = _MetaVifi.usdc();
    mvRefusedParameters(e, ghostMvCurrencyIdOne);
    mvRefusedCurrencyBooks();
    mvRefusedVaultBooks();
    mvRefusedVenue();
    mvRefusedPools();
    mvRefusedClocks(e);
    setupPoolManagerUnlocked(pm);
    mvTripNothingOpenWithV4();
    mvRefusedDeployment(e);
    require(e.msg.sender != _MetaVifi && e.msg.sender != pm && e.msg.sender != ghostMvOneCurrencyFt
        && e.msg.sender != ghostMvOneCurrencyRt && e.msg.sender != usdc,
        "SCOPE: a caller outside the protocol");
    require(ghostERC20Balances128[usdc][e.msg.sender] == 0
        && ghostERC20Balances128[ghostMvOneCurrencyFt][e.msg.sender] == MV_REFUSED_HOLDER_FIAT(),
        "SCOPE: the caller holds the fiat tokens its purchase gave and no USDC");
    mvRefusedVenueApart();
    mvRealFiatHolders();
    mvRealUnreadLimits();
    mvRealCoreOffPrecompiles();
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas,
    // ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas, ayc.max_gain_rate_bps)
    require(_MetaVifi.ayc.params[ghostMvVenueOne].readGas == 280000
        && _MetaVifi.ayc.params[ghostMvVenueOne].writeGas == 690000
        && _MetaVifi.ayc.params[ghostMvVenueOne].maxGainRateBps == 2000,
        "SCOPE: the venue's gas caps and gain rate at the deployment's config");
}

// The payer model's record, for the one exit of that start, which pays 998 USDC. The core calls its payer after v4 has
// answered the swap and before it settles with v4, so the exit's size and v4's answer are both pinned here.
override function payVARQCallbackCVL(address payer, address core, bytes32 id, address token, uint256 owed) {
    address pm = _MetaVifi.poolManager();
    bytes32 pid = mvTripPoolId();
    require(id == ghostMvCurrencyIdOne && token == ghostMvOneCurrencyFt && to_mathint(owed) == MV_REFUSED_FIAT_IN(),
        "SCOPE: the one exit that redeems 1,000 USDC, asked for the fiat tokens the code computes");
    require(ghostPoolManagerSqrtPriceX96[pm][pid] == 644582374679495246324468654613
        && ghostPoolManagerTick[pm][pid] == 41927
        && ghostPoolManagerLiquidity128[pm][pid] == 407584347098855110096319,
        "TRUSTED: v4 leaves the pool at its own price and tick after the purchase, the liquidity unchanged");
    require(ghostPoolManagerCurrencyDelta[pm][core][ghostMvOneCurrencyRt] == 1000000000000000000000
        && ghostPoolManagerCurrencyDelta[pm][core][ghostMvOneCurrencyFt] == 0 - MV_REFUSED_FIAT_TO_POOL(),
        "TRUSTED: v4 owes the 1,000 redemption tokens bought and is owed the fiat tokens its curve asks");
    ghostVARQCallbackCalls = ghostVARQCallbackCalls + 1;
    ghostVARQCallbackLastPayer = payer;
    ghostVARQCallbackLastId = id;
    ghostVARQCallbackLastToken = token;
    ghostVARQCallbackLastOwed256 = owed;
    ghostVARQCallbackLastPaid256 = owed;
    // SCOPE: the caller pays the fiat tokens it is asked for and sends nothing more
    require(transferERC20CVL(token, payer, core, owed), "ASSERT: the payer's transfer succeeds");
}

// NOTE: The rules as written, over the setup above; the rules' own run files take any start.
// NOTE: The recipient and the callback data stay the rules' free inputs. Every contraction that returns has asked its
// payer once, so the pins in the payer's answer hold for each of them.
use rule vtMvAContractionNeverRaisesTheFloat;

// NOTE: At the contraction only; the expansion has a start and a run file of its own.
use rule vtMvASwapMintsAndBurnsTheLegsAtTheCoreOnly;
