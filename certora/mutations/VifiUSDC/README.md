# Mutations for `VifiUSDC` (`src/vault/VifiUSDC.sol`)

Each numbered file breaks the contract above with one focused edit of a single line; the listed rule(s) caught it. <!-- Generated from the mutant files; do not edit by hand. -->

| # | What we test |
|---|---|
| [301](#vifiusdc-301) | setFees no longer has the keeper mark the yield first, so a fee change bills elapsed time on an unmarked NAV.<br>Caught by: [`hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark`](../../specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L25) |
| [302](#vifiusdc-302) | the entry fee rounds down, so a deposit whose fee is not a whole raw unit pays less than its bps of the deposit.<br>Caught by: [`hlVuADepositChargesAtLeastItsEntryFeeRate`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_fee_floor_faces.spec#L60) |
| [305](#vifiusdc-305) | a fee change no longer marks the yield before it bills the elapsed fees, so the old performance rate is billed on a share price no mark refreshed.<br>Caught by: [`hlVuAFeeChangeBillsTheOldPerformanceRateOnlyAfterAMark`](../../specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L39) |
| [306](#vifiusdc-306) | a fee change no longer marks the yield before it bills the elapsed fees, so switching the performance fee on starts it on unmarked yield.<br>Caught by: [`hlVuSwitchingThePerformanceFeeOnMarksFirst`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_perf_fee_switch_mark.spec#L19) |
| [307](#vifiusdc-307) | the entry fee rounds down again, so a mint books up to one raw unit less than its rate of its gross.<br>Caught by: [`hlVuAMintChargesAtLeastItsEntryFeeRate`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_fee_floor_faces.spec#L29) |
| [308](#vifiusdc-308) | the exit fee of an epoch strike rounds down again, so the batch pays up to one raw unit less than its rate.<br>Caught by: [`hlVuAStrikeChargesAtLeastItsExitFeeRate`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_fee_floor_faces.spec#L45) |
| [329](#vifiusdc-329) | a mint charges one USDC unit more than the gross its shares cost.<br>Caught by: [`hlVuAMintChargesItsGrossAtTheBookNotedOnArrival`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_mint_price_kept_fee_up.spec#L42) |
| [357](#vifiusdc-357) | an open vault reports a mint limit of the largest 128-bit number instead of no limit.<br>Caught by: [`rcVuANewVaultOffersItselfUnlimitedDepositsAndMints`](../../specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_vault_receiver.spec#L52) |
| [360](#vifiusdc-360) | a deposit or mint naming the zero address gives the shares to the caller.<br>Caught by: [`rvUmMintRefusesTheZeroReceiver`](../../specs/VifiUSDC_LinkedMetaVifi/VifiUSDC_LinkedMetaVifi_properties/VifiUSDC_LinkedMetaVifi_properties_capacity_views.spec#L64) |
| [361](#vifiusdc-361) | an exit-fee change also reprices shares already queued in the open epoch.<br>Caught by: [`hlVuAnExitFeeChangeLeavesQueuedSharesAtTheirRequestFeeRoundedUp`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_exit_fee_queued_ceil.spec#L22) |
| [368](#vifiusdc-368) | the management fee of a long gap is no longer capped at the NAV.<br>Caught by: [`hlVuAManagementAccrualChargesAtMostTheNav`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_time_fee_cap.spec#L16) |
| [371](#vifiusdc-371) | a claim leaves the amount it pays among the vault's debts.<br>Caught by: [`hlVuAClaimCostsTheStayersAtMostTwoUnitsPerVenuePull`](../../specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L74) |
| [375](#vifiusdc-375) | the vault no longer claims the ERC-7575 interface id.<br>Caught by: [`hlVuTheVaultClaimsTheErc7575InterfaceId`](../../specs/vault/VifiUSDC/VifiUSDC_high_level_calls/VifiUSDC_high_level_erc7575_interface.spec#L8) |
| [399](#vifiusdc-399) | a mint's gross-up is one unit too high, so minting a deposit's shares can cost more than the deposit.<br>Caught by: [`hlVuMintingADepositsSharesCostsAtMostTheDepositByItsRoundings`](../../specs/vault/VifiUSDC/VifiUSDC_pricing/VifiUSDC_pricing_parity_light.spec#L46) |
| [400](#vifiusdc-400) | a mint prices its shares' worth rounded down, so it can pay less USDC than its shares are worth.<br>Caught by: [`hlVuAMintKeepsTheSharePriceByItsRoundings`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_mint_price_kept_light.spec#L52) |
| [401](#vifiusdc-401) | setFees no longer has the keeper mark the yield first, so it bills elapsed time on an unmarked NAV.<br>Caught by: [`hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark`](../../specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L25) |

## VifiUSDC #301

setFees no longer has the keeper mark the yield first, so a fee change bills elapsed time on an unmarked NAV.

- **Mutant:** [`301.sol`](301.sol)
- **Caught by:** [`hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark`](../../specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L25)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 301`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_fee_change_mark.conf --rule hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -145,7 +145,7 @@
         if (_entryFeeBps < minimumLegFee) revert Errors.Vault__EntryFeeBelowDepthFloor(_entryFeeBps, minimumLegFee);
         if (_exitFeeBps < minimumLegFee) revert Errors.Vault__ExitFeeBelowDepthFloor(_exitFeeBps, minimumLegFee);
 
-        if (totalSupply() != 0) _markBeforePricing();
+        // MUTATION: a fee change no longer marks the yield before it bills the elapsed fees
         // Accrue fees on marked gain and elapsed time at the rates in effect before this call.
         _accrueTimeFees();
 
```

## VifiUSDC #302

the entry fee rounds down, so a deposit whose fee is not a whole raw unit pays less than its bps of the deposit.

- **Mutant:** [`302.sol`](302.sol)
- **Caught by:** [`hlVuADepositChargesAtLeastItsEntryFeeRate`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_fee_floor_faces.spec#L60)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 302`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_fees/high_level_fee_floor_faces.conf --rule hlVuADepositChargesAtLeastItsEntryFeeRate`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -511,7 +511,7 @@
 
     /// @dev The fee charged on gross USDC, rounded up to a raw unit.
     function _entryFee(uint256 assets) internal view returns (uint256) {
-        return Math.mulDiv(assets, entryFeeBps, BPS, Math.Rounding.Ceil);
+        return Math.mulDiv(assets, entryFeeBps, BPS); // MUTATION: the entry fee rounds down again
     }
 
     /// @dev The minimum gross USDC that leaves enough net assets after the rounded-up entry fee.
```

## VifiUSDC #305

a fee change no longer marks the yield before it bills the elapsed fees, so the old performance rate is billed on a share price no mark refreshed.

- **Mutant:** [`305.sol`](305.sol)
- **Caught by:** [`hlVuAFeeChangeBillsTheOldPerformanceRateOnlyAfterAMark`](../../specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L39)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 305`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_fee_change_mark.conf --rule hlVuAFeeChangeBillsTheOldPerformanceRateOnlyAfterAMark`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -145,7 +145,7 @@
         if (_entryFeeBps < minimumLegFee) revert Errors.Vault__EntryFeeBelowDepthFloor(_entryFeeBps, minimumLegFee);
         if (_exitFeeBps < minimumLegFee) revert Errors.Vault__ExitFeeBelowDepthFloor(_exitFeeBps, minimumLegFee);
 
-        if (totalSupply() != 0) _markBeforePricing();
+        // MUTATION: a fee change no longer marks the yield before it bills the elapsed fees
         // Accrue fees on marked gain and elapsed time at the rates in effect before this call.
         _accrueTimeFees();
 
```

## VifiUSDC #306

a fee change no longer marks the yield before it bills the elapsed fees, so switching the performance fee on starts it on unmarked yield.

- **Mutant:** [`306.sol`](306.sol)
- **Caught by:** [`hlVuSwitchingThePerformanceFeeOnMarksFirst`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_perf_fee_switch_mark.spec#L19)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 306`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_fees/high_level_perf_fee_switch_mark.conf --rule hlVuSwitchingThePerformanceFeeOnMarksFirst`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -145,7 +145,7 @@
         if (_entryFeeBps < minimumLegFee) revert Errors.Vault__EntryFeeBelowDepthFloor(_entryFeeBps, minimumLegFee);
         if (_exitFeeBps < minimumLegFee) revert Errors.Vault__ExitFeeBelowDepthFloor(_exitFeeBps, minimumLegFee);
 
-        if (totalSupply() != 0) _markBeforePricing();
+        // MUTATION: a fee change no longer marks the yield before it bills the elapsed fees
         // Accrue fees on marked gain and elapsed time at the rates in effect before this call.
         _accrueTimeFees();
 
```

## VifiUSDC #307

the entry fee rounds down again, so a mint books up to one raw unit less than its rate of its gross.

- **Mutant:** [`307.sol`](307.sol)
- **Caught by:** [`hlVuAMintChargesAtLeastItsEntryFeeRate`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_fee_floor_faces.spec#L29)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 307`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_fees/high_level_fee_floor_faces.conf --rule hlVuAMintChargesAtLeastItsEntryFeeRate`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -511,7 +511,7 @@
 
     /// @dev The fee charged on gross USDC, rounded up to a raw unit.
     function _entryFee(uint256 assets) internal view returns (uint256) {
-        return Math.mulDiv(assets, entryFeeBps, BPS, Math.Rounding.Ceil);
+        return Math.mulDiv(assets, entryFeeBps, BPS); // MUTATION: the entry fee rounds down again
     }
 
     /// @dev The minimum gross USDC that leaves enough net assets after the rounded-up entry fee.
```

## VifiUSDC #308

the exit fee of an epoch strike rounds down again, so the batch pays up to one raw unit less than its rate.

- **Mutant:** [`308.sol`](308.sol)
- **Caught by:** [`hlVuAStrikeChargesAtLeastItsExitFeeRate`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_fee_floor_faces.spec#L45)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 308`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_fees/high_level_fee_floor_faces.conf --rule hlVuAStrikeChargesAtLeastItsExitFeeRate`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -261,7 +261,7 @@
         uint256 price = Math.mulDiv(liveNav() + _virtualAssets(), 1e18, supply + 10 ** _decimalsOffset());
 
         uint256 grossObligations = Math.mulDiv(batch, price, SHARE_PRICE_TO_USDC);
-        uint256 fee = Math.mulDiv(grossObligations, current.exitFeeBps, BPS, Math.Rounding.Ceil);
+        uint256 fee = Math.mulDiv(grossObligations, current.exitFeeBps, BPS); // MUTATION: the exit fee rounds down again
 
         current.pE = price;
         current.obligation = grossObligations - fee;
```

## VifiUSDC #329

a mint charges one USDC unit more than the gross its shares cost.

- **Mutant:** [`329.sol`](329.sol)
- **Caught by:** [`hlVuAMintChargesItsGrossAtTheBookNotedOnArrival`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_mint_price_kept_fee_up.spec#L42)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 329`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_fees/high_level_mint_price_kept_fee_up.conf --rule hlVuAMintChargesItsGrossAtTheBookNotedOnArrival`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -517,7 +517,7 @@
     /// @dev The minimum gross USDC that leaves enough net assets after the rounded-up entry fee.
     function _grossForShares(uint256 shares, uint256 netNav) internal view returns (uint256) {
         uint256 net = _toAssets(shares, netNav, Math.Rounding.Ceil);
-        return Math.mulDiv(net, BPS, BPS - entryFeeBps, Math.Rounding.Ceil);
+        return Math.mulDiv(net, BPS, BPS - entryFeeBps, Math.Rounding.Ceil) + 1; // MUTATION: a mint charges one USDC unit more than the gross its shares cost
     }
 
     /// @dev Whether a deposit or mint can go through: not paused, no termination pending, no frozen silent
```

## VifiUSDC #357

an open vault reports a mint limit of the largest 128-bit number instead of no limit.

- **Mutant:** [`357.sol`](357.sol)
- **Caught by:** [`rcVuANewVaultOffersItselfUnlimitedDepositsAndMints`](../../specs/vault/VifiUSDC/VifiUSDC_erc4626/VifiUSDC_erc4626_max_vault_receiver.spec#L52)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 357`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_erc4626/erc4626_max_vault_receiver.conf --rule rcVuANewVaultOffersItselfUnlimitedDepositsAndMints`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -792,7 +792,7 @@
 
     /// @inheritdoc IVifiUSDC
     function maxMint(address) public view override(ERC4626, IVifiUSDC) returns (uint256) {
-        return _depositOpen() ? type(uint256).max : 0;
+        return _depositOpen() ? type(uint128).max : 0; // MUTATION: the mint limit is a 128-bit one
     }
 
     /// @inheritdoc IVifiUSDC
```

## VifiUSDC #360

a deposit or mint naming the zero address gives the shares to the caller.

- **Mutant:** [`360.sol`](360.sol)
- **Caught by:** [`rvUmMintRefusesTheZeroReceiver`](../../specs/VifiUSDC_LinkedMetaVifi/VifiUSDC_LinkedMetaVifi_properties/VifiUSDC_LinkedMetaVifi_properties_capacity_views.spec#L64)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 360`
- **Run on clean src:** `certoraRun certora/confs/VifiUSDC_LinkedMetaVifi/VifiUSDC_LinkedMetaVifi_properties/properties_capacity_views.conf --rule rvUmMintRefusesTheZeroReceiver`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -667,7 +667,7 @@
             );
             if (baseline > highWaterMark) highWaterMark = baseline;
         }
-        _mint(receiver, shares);
+        _mint(receiver == address(0) ? msg.sender : receiver, shares); // MUTATION: shares for nobody go to the caller
         IERC20(i_usdc).safeTransferFrom(msg.sender, address(this), assets);
         IERC20(i_usdc).forceApprove(i_metaVifi, assets);
         ICustodian(i_metaVifi).putFloat(assets);
```

## VifiUSDC #361

an exit-fee change also reprices shares already queued in the open epoch.

- **Mutant:** [`361.sol`](361.sol)
- **Caught by:** [`hlVuAnExitFeeChangeLeavesQueuedSharesAtTheirRequestFeeRoundedUp`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_exit_fee_queued_ceil.spec#L22)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 361`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_fees/high_level_exit_fee_queued_ceil.conf --rule hlVuAnExitFeeChangeLeavesQueuedSharesAtTheirRequestFeeRoundedUp`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -158,7 +158,7 @@
         // An open epoch nobody has joined has no queued request to protect, so it takes the new rate. An
         // epoch holding a request, open or past its cutoff, keeps the rate it opened with.
         uint64 open = epochIndex;
-        if (epochs[open].sharesRequested == 0) epochs[open].exitFeeBps = _exitFeeBps;
+        epochs[open].exitFeeBps = _exitFeeBps; // MUTATION: a joined epoch takes the new rate too
         mgmtFeeBps = _mgmtFeeBps;
         perfFeeBps = _perfFeeBps;
         _settleFees();
```

## VifiUSDC #368

the management fee of a long gap is no longer capped at the NAV.

- **Mutant:** [`368.sol`](368.sol)
- **Caught by:** [`hlVuAManagementAccrualChargesAtMostTheNav`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_time_fee_cap.spec#L16)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 368`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_fees/high_level_time_fee_cap.conf --rule hlVuAManagementAccrualChargesAtMostTheNav`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -418,7 +418,7 @@
 
         if (mgmt != 0 && present != last) {
             // One accrual never charges more than the NAV it is charged on, however long the gap.
-            mgmtOwed = Math.min(Math.mulDiv(booked, uint256(mgmt) * (present - last), uint256(BPS) * 365 days), booked);
+            mgmtOwed = Math.mulDiv(booked, uint256(mgmt) * (present - last), uint256(BPS) * 365 days); // MUTATION: the management fee has no cap
         }
         uint256 owed = mgmtOwed;
         // The performance check runs on every call, not once per block, so a fulfilment in the same
```

## VifiUSDC #371

a claim leaves the amount it pays among the vault's debts.

- **Mutant:** [`371.sol`](371.sol)
- **Caught by:** [`hlVuAClaimCostsTheStayersAtMostTwoUnitsPerVenuePull`](../../specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_claim_friction.spec#L74)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 371`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_high_level/claim_friction.conf --rule hlVuAClaimCostsTheStayersAtMostTwoUnitsPerVenuePull`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -570,7 +570,7 @@
         claimed[epoch][controller] += shares;
         epochClaimedShares[epoch] += shares;
         epochDelivered[epoch] += assets;
-        outstandingObligation -= assets;
+        // MUTATION: the paid amount stays a debt
         uint256 release = _closeEpoch(epoch);
 
         if (release != 0) ICustodian(i_metaVifi).releaseFloat(release);
```

## VifiUSDC #375

the vault no longer claims the ERC-7575 interface id.

- **Mutant:** [`375.sol`](375.sol)
- **Caught by:** [`hlVuTheVaultClaimsTheErc7575InterfaceId`](../../specs/vault/VifiUSDC/VifiUSDC_high_level_calls/VifiUSDC_high_level_erc7575_interface.spec#L8)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 375`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_high_level_calls/high_level_erc7575_interface.conf --rule hlVuTheVaultClaimsTheErc7575InterfaceId`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -843,7 +843,7 @@
     /// ERC-7575 id is the ERC-4626 id plus share()
     function supportsInterface(bytes4 interfaceId) public pure override returns (bool) {
         return interfaceId == type(IERC165).interfaceId || interfaceId == type(IERC4626).interfaceId
-            || interfaceId == type(IERC4626).interfaceId ^ IVifiUSDC.share.selector
+            || interfaceId == type(IERC4626).interfaceId // MUTATION: the ERC-7575 id is not claimed
             || interfaceId == type(IERC7540Operator).interfaceId || interfaceId == type(IERC7540Redeem).interfaceId;
     }
 
```

## VifiUSDC #399

a mint's gross-up is one unit too high, so minting a deposit's shares can cost more than the deposit.

- **Mutant:** [`399.sol`](399.sol)
- **Caught by:** [`hlVuMintingADepositsSharesCostsAtMostTheDepositByItsRoundings`](../../specs/vault/VifiUSDC/VifiUSDC_pricing/VifiUSDC_pricing_parity_light.spec#L46)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 399`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_pricing/pricing_parity_light.conf --rule hlVuMintingADepositsSharesCostsAtMostTheDepositByItsRoundings`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -517,7 +517,7 @@
     /// @dev The minimum gross USDC that leaves enough net assets after the rounded-up entry fee.
     function _grossForShares(uint256 shares, uint256 netNav) internal view returns (uint256) {
         uint256 net = _toAssets(shares, netNav, Math.Rounding.Ceil);
-        return Math.mulDiv(net, BPS, BPS - entryFeeBps, Math.Rounding.Ceil);
+        return Math.mulDiv(net, BPS, BPS - entryFeeBps, Math.Rounding.Ceil) + 1; // MUTATION: one unit more
     }
 
     /// @dev Whether a deposit or mint can go through: not paused, no termination pending, no frozen silent
```

## VifiUSDC #400

a mint prices its shares' worth rounded down, so it can pay less USDC than its shares are worth.

- **Mutant:** [`400.sol`](400.sol)
- **Caught by:** [`hlVuAMintKeepsTheSharePriceByItsRoundings`](../../specs/vault/VifiUSDC/VifiUSDC_fees/VifiUSDC_high_level_mint_price_kept_light.spec#L52)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 400`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_fees/high_level_mint_price_kept_light.conf --rule hlVuAMintKeepsTheSharePriceByItsRoundings`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -516,7 +516,7 @@
 
     /// @dev The minimum gross USDC that leaves enough net assets after the rounded-up entry fee.
     function _grossForShares(uint256 shares, uint256 netNav) internal view returns (uint256) {
-        uint256 net = _toAssets(shares, netNav, Math.Rounding.Ceil);
+        uint256 net = _toAssets(shares, netNav, Math.Rounding.Floor); // MUTATION: the shares' worth rounds down
         return Math.mulDiv(net, BPS, BPS - entryFeeBps, Math.Rounding.Ceil);
     }
 
```

## VifiUSDC #401

setFees no longer has the keeper mark the yield first, so it bills elapsed time on an unmarked NAV.

- **Mutant:** [`401.sol`](401.sol)
- **Caught by:** [`hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark`](../../specs/vault/VifiUSDC/VifiUSDC_high_level/VifiUSDC_high_level_fee_change_mark.spec#L25)
- **Reproduce (→ VIOLATED):** `./certora/mutations/run_mutation.sh VifiUSDC 401`
- **Run on clean src:** `certoraRun certora/confs/vault/VifiUSDC/VifiUSDC_high_level/high_level_fee_change_mark_admitted.conf --rule hlVuAFeeChangeBillsTheManagementFeeOnlyAfterAMark`

```diff
--- a/src/vault/VifiUSDC.sol
+++ b/src/vault/VifiUSDC.sol
@@ -145,7 +145,7 @@
         if (_entryFeeBps < minimumLegFee) revert Errors.Vault__EntryFeeBelowDepthFloor(_entryFeeBps, minimumLegFee);
         if (_exitFeeBps < minimumLegFee) revert Errors.Vault__ExitFeeBelowDepthFloor(_exitFeeBps, minimumLegFee);
 
-        if (totalSupply() != 0) _markBeforePricing();
+        // MUTATION: a fee change no longer marks the yield before it bills the elapsed fees
         // Accrue fees on marked gain and elapsed time at the rates in effect before this call.
         _accrueTimeFees();
 
```

