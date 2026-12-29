// With no time fee, the price a deposit, mint, withdrawal or redemption strikes and what it moves. Own file: its own definitions.

import "../VifiUSDC_state/VifiUSDC_valid_state.spec";
import "../setup/core/VifiUSDC_solo.spec";
import "../setup/pricing/VifiUSDC_pricing_parity_split_definitions.spec";

// The pricing parity rules' four functions, one call each: the price each strikes and what it moves.

// The scene's neighbour models, bound at every setup.
override function setupVifiUSDCModels() {
    setupVifiUSDCNeighbours();
}

// SCOPE: on this conf the keeper's mark books nothing, so each function prices on the NAV read before it.
override function onMarkVifiKeeperCVL(env e) {
}

// --- high_level ---

// VU-HL-100a: without time fee or revaluation, a deposit's net buys shares at the prior NAV.
// NOTE: The net is the deposit less its rounded-up entry fee; the supply moves by the shares the deposit returns.
rule hlVuWithNoTimeFeeADepositMintsItsNetsSharesAtTheNavBeforeIt(env e, uint256 assets, address receiver) {
    setupVifiUSDCValidState(e);
    vuPpNoTimeFee();
    mathint n = liveNav(e);
    mathint s = ghostERC20TotalSupply256[_VifiUSDC];
    mathint net = assets - vuPpEntryFee(assets, ghostVuEntryFeeBps16);

    uint256 shares = deposit(e, assets, receiver);

    assert(to_mathint(shares) == vuPpShares(net, n, s), "the deposit mints its net's shares at the NAV before it");
    assert(to_mathint(liveNav(e)) == n + net * USDC_TO_WAD_VU_CVL()
        && ghostERC20TotalSupply256[_VifiUSDC] == s + shares,
        "the deposit moves the NAV by its net and the supply by its shares");
}

// VU-HL-100b: without time fee or revaluation, a mint charges its shares' gross at the prior NAV.
// NOTE: The net is the gross less its rounded-up entry fee; the supply moves by the shares minted.
rule hlVuWithNoTimeFeeAMintChargesItsSharesGrossAtTheNavBeforeIt(env e, uint256 shares, address receiver) {
    setupVifiUSDCValidState(e);
    vuPpNoTimeFee();
    mathint n = liveNav(e);
    mathint s = ghostERC20TotalSupply256[_VifiUSDC];
    mathint fee = ghostVuEntryFeeBps16;

    uint256 charged = mint(e, shares, receiver);

    assert(to_mathint(charged) == vuPpGross(shares, n, s, fee),
        "the mint charges its shares' gross at the NAV before it");
    assert(to_mathint(liveNav(e)) == n + (charged - vuPpEntryFee(charged, fee)) * USDC_TO_WAD_VU_CVL()
        && ghostERC20TotalSupply256[_VifiUSDC] == s + shares,
        "the mint moves the NAV by its net and the supply by its shares");
}

// VU-HL-100c: a withdrawal claims its assets' rounded-up shares and leaves its epoch's price unmoved.
// NOTE: The head walk discharges nothing; the claimable falls by at least the shares, a dust remainder aside.
rule hlVuAWithdrawalClaimsTheRoundedUpShareOfItsAssets(env e, uint256 assets, address receiver, address controller) {
    setupVifiUSDCValidState(e);
    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    vuPpHeadWalkDischargesNothing(e, controller, ep);
    mathint o = ghostVuEpochObligation256[ep];
    mathint r = ghostVuEpochSharesRequested256[ep];
    mathint c = claimableExt(e, ep, controller);

    uint256 shares = withdraw(e, assets, receiver, controller);

    assert(found && to_mathint(shares) == mulDivRoundingCVL(assets, r, o, true),
        "the withdrawal claims the rounded-up share of its assets in its head epoch");
    assert(ghostVuEpochObligation256[ep] == o && ghostVuEpochSharesRequested256[ep] == r
        && to_mathint(claimableExt(e, ep, controller)) <= c - shares,
        "the epoch's price stays and its claimable falls by at least the shares");
}

// VU-HL-100d: a redemption reports the floored share of its head epoch's obligation.
// NOTE: The head walk discharges nothing; the epoch's obligation and requested shares are read before the call.
rule hlVuARedemptionPaysTheFlooredShareOfItsEpoch(env e, uint256 shares, address receiver, address controller) {
    setupVifiUSDCValidState(e);
    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    vuPpHeadWalkDischargesNothing(e, controller, ep);
    mathint o = ghostVuEpochObligation256[ep];
    mathint r = ghostVuEpochSharesRequested256[ep];
    mathint c = claimableExt(e, ep, controller);

    uint256 paid = redeem(e, shares, receiver, controller);

    assert(found && to_mathint(shares) <= c && to_mathint(paid) == mulDivRoundingCVL(shares, o, r, false),
        "the redemption pays the floored share of its head epoch's obligation, within the claimable");
}

// --- reachability ---

// VU-RC-46: a redemption clearing an earlier epoch first can pass the claimable read before it.
// NOTE: The walk's release of float may lift the clamp that the read before the call met.
rule rcVuARedemptionWhoseHeadWalkDischargesCanPassThePreCallClaimable(env e, uint256 shares, address receiver,
    address controller)
{
    setupVifiUSDCValidState(e);
    uint64 ep;
    bool found;
    ep, found = peekHeadExt(e, controller);
    mathint c = claimableExt(e, ep, controller);
    require(found && controllerEpochAt(e, controller, require_uint256(ghostVuClaimHead256[controller])) != ep,
        "SCOPE: the head walk discharges an earlier epoch before the head");

    redeem(e, shares, receiver, controller);

    satisfy(to_mathint(shares) > c, "a redemption past the claimable read before it goes through");
}
