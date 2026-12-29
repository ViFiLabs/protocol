// The helper functions of the VifiUSDC LinkedMetaVifi capacity-view runners, which import this file: when each vault
// door's own limit view promises the door goes through, each condition named for what it says.

// The books a deposit or a claim moves stay inside USDC's width: the core's float with the amount and its purse, the
// vault's queued fees and its share supply.
function umCapacityBooksWithinUsdcWidth(mathint amount) returns bool {
    return ghostMvAU256 + amount <= max_uint128 && ghostMvTU256 <= max_uint128
        && ghostVuPendingFees256 <= max_uint128 && ghostERC20TotalSupply256[_VifiUSDC] <= max_uint128;
}

// The call sends no ether.
function umCapacitySendsNoEther(env e) returns bool {
    return e.msg.value == 0;
}

// The caller is not the vault, and the call comes no earlier than the vault's last fee accrual.
function umCapacityCallerOutsideTheVaultAfterItsLastAccrual(env e) returns bool {
    return e.msg.sender != _VifiUSDC && to_mathint(e.block.timestamp) >= ghostVuLastFeeAccrual64;
}

// A transaction its caller opens, sending no ether, no earlier than the vault's last fee accrual.
function umCapacityCallerOpensIt(env e) returns bool {
    return umCapacitySendsNoEther(e) && umCapacityCallerOutsideTheVaultAfterItsLastAccrual(e);
}

// The receiver is not the zero address.
function umCapacityReceiverIsNotZero(address receiver) returns bool {
    return receiver != 0;
}

// The receiver is not the vault, which refuses to be paid its own shares or a claim.
function umCapacityReceiverIsNotTheVault(address receiver) returns bool {
    return receiver != _VifiUSDC;
}

// The floor of a quotient, bracketed by products as the scene's mulDivRoundingCVL is; the denominator is positive.
function umCapacityFloorOf(mathint numerator, mathint denominator) returns mathint {
    mathint quotient;
    require(quotient * denominator <= numerator && (quotient + 1) * denominator > numerator,
        "SAFE: binds the quotient, the one integer the two products bracket");
    return quotient;
}

// Shares are live and the time fee a deposit or a mint takes first leaves the holders some equity, or no share is out:
// VifiUSDC._accrueTimeFees on the live NAV before the call, then _priceDefined. The mark is taken to move no value.
function umCapacityTimeFeeLeavesAPrice(env e) returns bool {
    mathint nav = _VifiUSDC.liveNav(e);
    mathint supply = ghostERC20TotalSupply256[_VifiUSDC];
    if (supply == 0) {
        return true;
    }
    if (ghostVuMgmtFeeBps16 == 0 && ghostVuPerfFeeBps16 == 0) {
        return nav > 0;
    }
    mathint elapsed = e.block.timestamp % 2^64 - ghostVuLastFeeAccrual64;
    mathint mgmt = 0;
    if (ghostVuMgmtFeeBps16 != 0 && elapsed > 0) {
        mathint rated = umCapacityFloorOf(nav * ghostVuMgmtFeeBps16 * elapsed,
            BPS_VU_CVL() * SECONDS_PER_YEAR_VU_CVL());
        mgmt = rated < nav ? rated : nav;
    }
    mathint perf = 0;
    if (ghostVuPerfFeeBps16 != 0) {
        mathint price = umCapacityFloorOf((nav - mgmt + USDC_TO_WAD_VU_CVL()) * 10^18,
            supply + 10^DECIMALS_OFFSET_VU_CVL());
        if (price > ghostVuHighWaterMark256) {
            mathint gain = umCapacityFloorOf((price - ghostVuHighWaterMark256) * supply, 10^18);
            perf = umCapacityFloorOf(gain * ghostVuPerfFeeBps16, BPS_VU_CVL());
        }
    }
    mathint queued = umCapacityFloorOf(mgmt + perf + ghostVuFeeDustWad256, USDC_TO_WAD_VU_CVL());
    return nav > queued * USDC_TO_WAD_VU_CVL();
}

// The keeper's mark, a deposit's or mint's first call out, goes through, as the rules' statements say.
function requireUmKeeperMarkGoesThrough() {
    require(!ghostVifiKeeperMarkRefuses[0],
        "SCOPE: the keeper's mark goes through, as the rule states; its model refuses the first mark on a free flag");
}

// The vault's deposit view reads open for the receiver.
function umDepositLimitReadsOpen(env e, address receiver) returns bool {
    return _VifiUSDC.maxDeposit(e, receiver) > 0;
}

// The deposit brings some USDC.
function umDepositAssetsArePositive(uint256 assets) returns bool {
    return assets > 0;
}

// Shares are already out, or the deposit meets the first deposit's minimum.
function umDepositMeetsTheFirstDepositMinimum(uint256 assets) returns bool {
    return ghostERC20TotalSupply256[_VifiUSDC] > 0 || to_mathint(assets) >= MIN_FIRST_DEPOSIT_VU_CVL();
}

// The deposit's assets less the entry fee buy at least one share at the pre-state's price.
function umDepositBuysAShare(env e, uint256 assets) returns bool {
    mathint fee = assets * ghostVuEntryFeeBps16 / BPS_VU_CVL();
    return _VifiUSDC.convertToShares(e, require_uint256(assets - fee)) > 0;
}

// The caller holds the USDC amount.
function umCapacityCallerHolds(env e, mathint amount) returns bool {
    return to_mathint(ghostERC20Balances128[_VifiUSDC.asset()][e.msg.sender]) >= amount;
}

// The caller has approved the vault for the USDC amount.
function umCapacityCallerApprovedTheVault(env e, mathint amount) returns bool {
    return to_mathint(ghostERC20Allowances256[_VifiUSDC.asset()][e.msg.sender][_VifiUSDC]) >= amount;
}

// A deposit the caller holds and has approved, inside the code's own minimums, while the deposit view reads open; the
// keeper's mark, the door's first call out, is taken to go through, as the rule's statement says.
function umDepositPromised(env e, uint256 assets, address receiver) returns bool {
    requireUmKeeperMarkGoesThrough();
    return umDepositLimitReadsOpen(e, receiver) && umCapacityCallerOpensIt(e) && umCapacityReceiverIsNotZero(receiver)
        && umCapacityReceiverIsNotTheVault(receiver) && umCapacityTimeFeeLeavesAPrice(e)
        && umDepositAssetsArePositive(assets) && umDepositMeetsTheFirstDepositMinimum(assets)
        && umDepositBuysAShare(e, assets) && umCapacityCallerHolds(e, assets)
        && umCapacityCallerApprovedTheVault(e, assets) && umCapacityBooksWithinUsdcWidth(assets);
}

// The USDC a mint of shares charges at the pre-state's NAV, VifiUSDC._grossForShares over liveNav with the virtual
// offset and assets of 10^12 each; the mint's own fee accrual can only lower that NAV, and the charge with it.
function umMintGrossAtThePreState(env e, uint256 shares) returns mathint {
    mathint supplyAndOffset = ghostERC20TotalSupply256[_VifiUSDC] + 10 ^ 12;
    mathint wad = (shares * (_VifiUSDC.liveNav(e) + 10 ^ 12) + supplyAndOffset - 1) / supplyAndOffset;
    mathint net = (wad + 10 ^ 12 - 1) / 10 ^ 12;
    return net == 0 ? 0 : (net - 1) * BPS_VU_CVL() / (BPS_VU_CVL() - ghostVuEntryFeeBps16) + 1;
}

// The vault's mint view reads open for the receiver.
function umMintLimitReadsOpen(env e, address receiver) returns bool {
    return _VifiUSDC.maxMint(e, receiver) > 0;
}

// The mint asks for some shares.
function umMintSharesArePositive(uint256 shares) returns bool {
    return shares > 0;
}

// Shares are already out, or the mint's charge meets the first deposit's minimum.
function umMintMeetsTheFirstDepositMinimum(mathint gross) returns bool {
    return ghostERC20TotalSupply256[_VifiUSDC] > 0 || gross >= MIN_FIRST_DEPOSIT_VU_CVL();
}

// A mint the caller funds at the pre-state's charge, inside the code's own minimums, while the mint view reads open;
// the keeper's mark, the door's first call out, is taken to go through, as the rule's statement says.
function umMintPromised(env e, uint256 shares, address receiver) returns bool {
    requireUmKeeperMarkGoesThrough();
    mathint gross = umMintGrossAtThePreState(e, shares);
    return umMintLimitReadsOpen(e, receiver) && umCapacityCallerOpensIt(e) && umCapacityReceiverIsNotZero(receiver)
        && umCapacityReceiverIsNotTheVault(receiver) && umCapacityTimeFeeLeavesAPrice(e)
        && umMintSharesArePositive(shares) && umMintMeetsTheFirstDepositMinimum(gross)
        && umCapacityCallerHolds(e, gross) && umCapacityCallerApprovedTheVault(e, gross)
        && umCapacityBooksWithinUsdcWidth(gross);
}

// The claim view announces a positive amount.
function umClaimLimitReadsOpen(uint256 cap) returns bool {
    return cap > 0;
}

// The controller makes the claim itself.
function umClaimCallerIsTheController(env e, address controller) returns bool {
    return e.msg.sender == controller;
}

// The core's reservation covers what the vault's funded epochs still owe.
function umClaimReservationCoversTheOpenEpochs(env e) returns bool {
    return to_mathint(_MetaVifi.aResU(e)) >= VU_OPEN_RESERVATION_USUM();
}

// The core's idle USDC covers the claim, so the claim asks no venue.
function umClaimCoveredByIdleUsdc(uint256 claimAssets) returns bool {
    return to_mathint(ghostERC20Balances128[_VifiUSDC.asset()][_MetaVifi]) >= to_mathint(claimAssets);
}

// A claim the controller makes for a receiver, paid from the core's idle USDC, while the core's reservation covers
// what the vault's funded epochs still owe.
function umClaimPromised(env e, uint256 claimAssets, address receiver, address controller) returns bool {
    return umCapacityCallerOpensIt(e) && umClaimCallerIsTheController(e, controller)
        && umCapacityReceiverIsNotZero(receiver) && umCapacityReceiverIsNotTheVault(receiver)
        && umClaimReservationCoversTheOpenEpochs(e)
        && umClaimCoveredByIdleUsdc(claimAssets) && umCapacityBooksWithinUsdcWidth(0);
}
