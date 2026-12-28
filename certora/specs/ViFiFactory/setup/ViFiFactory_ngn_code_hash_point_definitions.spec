// NGN's own admission on a freshly deployed factory, with code hash reads marked, for the spec that imports this file.

import "ViFiFactory_create_currency_ngn_point_definitions.spec";

using MetaVifiRegistrationStandIn as _VfPointCore;
using AirlockLib as _VfAirlockLib;
using AycLib as _VfAycLib;
using GuarantorLib as _VfGuarantorLib;
using MintLib as _VfMintLib;
using OtcLib as _VfOtcLib;
using TerminationLib as _VfTerminationLib;
using VARQLib as _VfVARQLib;
using WaterfallLib as _VfWaterfallLib;

// The addresses whose code hash a call reads, marked by the opcode hook below; the start clears the marks.
persistent ghost mapping(address => bool) ghostVfPointCodeHashRead;

// SAFE: marks the address an EXTCODEHASH reads and leaves the hash the Prover gives free
hook EXTCODEHASH(address a) bytes32 h {
    ghostVfPointCodeHashRead[a] = true;
}

// Every number of NGN's admission, as the client's files give it.
function requireVfNgnParameters(ViFiFactory.CurrencyParams p) {
    require(p.currencyName.length == 3, "SCOPE: a three-letter name, as the config's NGN");
    // (config: config/ngn.config.toml currency.genesis.provision, currency.8453.premium, currency.genesis.buffer)
    require(p.provision == 100000000000 && p.premium == 66450000000000000000 && p.buffer == 500000000000000000,
        "SCOPE: the config's genesis: a provision of 100,000 USDC, a premium of 66.45, half of it the buffer");
    // (config: config/ngn.config.toml currency.fee.gamma, currency.fee.alpha_bps)
    require(p.gamma == 2000000000000000 && p.alphaBps == 10000 && p.ssammFee == 0 && p.vpammFee == 0,
        // (config: config/ngn.config.toml currency.ssamm.fee, currency.vpamm.fee)
        "UNSAFE: only the client's 20 bps swap fee is checked, all of it to the vault; no pool fee");
    // (config: config/ngn.config.toml currency.theta_min, currency.ssamm.amplification, currency.vpamm.tick_spacing)
    require(p.thetaMin == 100000000000000000 && p.ssammA == 1000 && p.vpammTickSpacing == 60,
        "SCOPE: the config's exit-depth floor, amplification and vpAMM spacing");
    // (config: config/ngn.config.toml currency.ssamm.commitment_lock, -) The scale follows currency.rwaFiat.decimals.
    require(ghostVfNgnCommitmentLock == 604800 && ghostVfNgnWadScale[p.ssammHook] == 1000000000000,
        "SCOPE: the ssAMM hook's lock of 7 days, and its scale for a six-decimal rwaFiat");
}

// The deployment's contracts and NGN's two hooks, each at an address of its own.
function requireVfNgnAddressesApart(env e, ViFiFactory.CurrencyParams p) {
    address ss = p.ssammHook;
    address varq = p.varqHook;
    address usdc = ghostVfNgnUsdc[_VfPointCore];
    address fiat = p.rwaFiat;
    require(p.issuer != 0 && fiat != 0 && usdc != 0 && e.msg.sender != varq && e.msg.sender != ss,
        "SCOPE: a named Issuer, two real tokens, and a keeper that is no hook");
    require(varq != ss && varq != _VfPointCore && varq != currentContract && varq != _NgnGate && varq != usdc
        && varq != fiat && ss != _VfPointCore && ss != currentContract && ss != _NgnGate && ss != usdc && ss != fiat
        && usdc != fiat && usdc != _VfPointCore && usdc != currentContract && usdc != _NgnGate
        && fiat != _VfPointCore && fiat != currentContract && fiat != _NgnGate,
        "SCOPE: the two hooks, the core, the factory, the gate, USDC and the rwaFiat apart");
}

// An address a deployed contract or a user can have: no precompile, and none of the core's libraries.
function vfNgnIsAPlainAddress(address a) returns bool {
    return to_mathint(a) > 65535 && a != _VfAirlockLib && a != _VfAycLib && a != _VfGuarantorLib && a != _VfMintLib
        && a != _VfOtcLib && a != _VfTerminationLib && a != _VfVARQLib && a != _VfWaterfallLib;
}

// The keeper, the Issuer, the two tokens and the two hooks at addresses a deployment can have.
function requireVfNgnPartiesReal(env e, ViFiFactory.CurrencyParams p) {
    address keeper = e.msg.sender;
    address issuer = p.issuer;
    address usdc = ghostVfNgnUsdc[_VfPointCore];
    address fiat = p.rwaFiat;
    require(vfNgnIsAPlainAddress(keeper) && vfNgnIsAPlainAddress(issuer) && vfNgnIsAPlainAddress(usdc)
        && vfNgnIsAPlainAddress(fiat) && vfNgnIsAPlainAddress(p.ssammHook) && vfNgnIsAPlainAddress(p.varqHook),
        "SCOPE: no party, token or hook is a precompile or one of the core's libraries");
    require(keeper != issuer && keeper != usdc && keeper != fiat && keeper != _VfPointCore && keeper != currentContract
        && keeper != _NgnGate,
        "SCOPE: the keeper is a contract of its own");
    require(issuer != usdc && issuer != fiat && issuer != _VfPointCore && issuer != currentContract
        && issuer != _NgnGate && issuer != p.ssammHook && issuer != p.varqHook,
        "SCOPE: the Issuer is an account of its own");
}

// The whole start: a factory wired by genesis, the gate at NGN's genesis rate, and the keeper's call.
function setupVfNgnCodeHashPoint(env e, ViFiFactory.CurrencyParams p) {
    setupEnv(e);
    require(to_mathint(e.block.timestamp) == 1794873600 && e.msg.value == 0, "SCOPE: the block of the admission");
    require(oracleGate() == _NgnGate, "TRUSTED: Deploy.genesis builds the factory with the gate");
    require(e.msg.sender == ghostVfNgnKeeper, "SCOPE: the core's bound keeper sends it, as the code demands");
    requireVfNgnParameters(p);
    requireVfNgnAddressesApart(e, p);
    requireVfNgnPartiesReal(e, p);
    // (config: config/ngn.config.toml zk_oracle.genesis_rate)
    require(_NgnGate.rate(e, keccak256(p.currencyName)) == 1329000000000000000000,
        "UNSAFE: only the config's genesis rate, 1,329, is checked");
    DataTypes.OracleGateState row = _NgnGate.currencyState(e, keccak256(p.currencyName));
    // (config: config/ngn.config.toml zk_oracle.band_bps, zk_oracle.move_budget_bps, zk_oracle.tau_o)
    require(row.guard.bandBps == 1000 && row.guard.moveBudgetBps == 2500 && row.guard.tauO == 86400
        // (config: config/ngn.config.toml zk_oracle.tau_m, zk_oracle.tau_stale)
        && row.guard.tauM == 86400 && row.guard.tauStale == 259200, "SCOPE: the gate's limits, as the config's NGN");
    require(row.acceptedAt == 1794873600 && row.acceptedPublishedAt == 0 && row.windowEnd == 1794960000
        && row.moveAccumBps == 0 && row.pendingRate == 0 && row.pendingDeadline == 0 && row.pendingPublishedAt == 0
        && row.pendingChargeWindowEnd == 0 && row.pendingChargeBps == 0 && !row.pendingReset,
        "SCOPE: NGN registered at the gate in the same block, with no price sent yet");
    // (config: config.toml fees.max_gamma)
    require(currentContract.i_maxGamma == 50000000000000000, "SCOPE: the factory's fee ceiling, 5%");
    require(!ghostVfPointCodeHashRead[p.varqHook], "SAFE: the mark starts clear, before any code hash is read");
}
