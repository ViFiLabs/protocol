# What claims, dust and fee changes leave to other holders

These rules follow a call through to what it leaves every other holder: a claim's cost, a redemption's payout, dust
clearing and a fee change's billing. Others replay claims from one saved state and check an epoch's order.

- `VifiUSDC_high_level.spec`, `VifiUSDC_high_level_[cdfl]*`: what dust clearing, a redemption's payout and a fee change's billing take, and leave to every other holder.
- `VifiUSDC_high_level_epoch_close_release.spec`: whether a call that closes an epoch has delivered all the USDC the epoch was funded.
- `VifiUSDC_claim_friction*`: what a claim costs the holders who stay: the venue loss spare cash covers, two units a pull, and whether at most one unit of price.
- `VifiUSDC_epoch_order.spec`: after a request opens an epoch, a retiming can leave it eligible past the next cutoff.
- `VifiUSDC_two_run_claims*`: from one saved state, while idle USDC covers them, claims pay the same rerun or after another user's.
