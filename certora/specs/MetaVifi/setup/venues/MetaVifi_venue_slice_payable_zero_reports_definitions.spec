// The start of the example where two venues can pay a payout only together, for the spec that imports this file.

// Own scene over the real AycLib.fund, the two listed venues as the payable twins of the venue stand-in; no core.
// UNSAFE: a venue that answers fewer than 32 bytes is out of scene.
// UNSAFE: a venue that burns its own gas is out of scene.
using WaterfallLibMarkHarness as _WaterfallMark;
using AycUsdcBalanceStub as _AycUsdcStub;

methods {
    // SAFE: a payout calls a venue only for its value, its report and a pull; the setup lists the two stand-ins alone
    // SAFE: fund's idle reads of its USDC balance land on the USDC's stub, which answers the token's ledger
    unresolved external in AycLib._ => DISPATCH [
        _.valuationInUSDC(),
        _.withdrawableNow(),
        _.withdrawExact(uint256,address),
        AycUsdcBalanceStub.balanceOf(address)
    ] default NONDET;

    // SAFE: the stub's balance of an account is the token ledger's, the answer every other USDC balance read gets
    function AycUsdcBalanceStub.balanceOf(address account) external returns (uint256)
        => balanceOfERC20CVL(calledContract, account);

    function _WaterfallMark.fund(uint256) external returns (uint256);
    function _WaterfallMark.usdcToken() external returns (address) envfree;
    function _WaterfallMark.venueCount() external returns (uint256) envfree;
    function _WaterfallMark.venueAt(uint256) external returns (address) envfree;
    function _WaterfallMark.watermarkOf(address) external returns (uint256) envfree;

    function AycVenueStandIn.payableAt(uint256) external returns (uint256) envfree;
    function AycVenueStandInB.payableAt(uint256) external returns (uint256) envfree;
}

// The payout of the example, in raw USDC units.
definition MV_ONLY_TOGETHER_PAYOUT() returns uint256 = 230000000000;

// fund's floor for one ask at the caps below: two reads and two writes, with the 1/64 reserve (AycLib._requireAsk).
hook GAS uint256 g {
    require(g >= 1970794, "SCOPE: the call holds fund's gas floor at every ask, so no refusal here comes from gas");
}

// The scene's contracts: the two venues, the core's harness and the USDC, whose balance reads the stub answers.
function setupMvOnlyTogetherScene(env e) {
    setupEnv(e);
    setupERC20();
    address token = _WaterfallMark.usdcToken();
    setupAycVenues(_WaterfallMark, token);
    require(token != _WaterfallMark, "SCOPE: USDC is a token of its own, not the core");
    // The USDC's address is free apart from the scene's other contracts; the stub sits there for fund's reads.
    require(token == _AycUsdcStub, "SAFE: the USDC sits at its balance stub");
}

// The registry: two listed venues, each on the gas caps the deployment gives its Morpho vault.
function mvOnlyTogetherVenueRows() {
    require(_WaterfallMark.venueCount() == 2 && _WaterfallMark.venueAt(0) == _AycVenueA
        && _WaterfallMark.venueAt(1) == _AycVenueB, "SCOPE: the registry lists the two venues, the first pays first");
    require(to_mathint(_AycVenueA) > 255 && to_mathint(_AycVenueB) > 255,
        "TRUSTED: a listed venue is a contract, no precompile");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
    require(currentContract.ayc.params[_AycVenueA].readGas == 280000
        // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.read_gas)
        && currentContract.ayc.params[_AycVenueB].readGas == 280000,
        "SCOPE: both venues on the read cap the deployment's config gives its Morpho vault");
    // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
    require(currentContract.ayc.params[_AycVenueA].writeGas == 690000
        // (config: config.toml ayc.gas.8453.0xbeef0e0834849acc03f0089f01f4f1eeb06873c9.write_gas)
        && currentContract.ayc.params[_AycVenueB].writeGas == 690000,
        "SCOPE: both venues on the write cap the deployment's config gives its Morpho vault");
    // (config: config.toml ayc.exposure_cap, -)
    require(currentContract.ayc.params[_AycVenueA].exposureCap == 500000000000
        && currentContract.ayc.params[_AycVenueB].exposureCap == 180000000000,
        "SCOPE: the first listing's cap of 500,000 USDC, and the second venue's cap stepped to 40% of the assets");
    require(_WaterfallMark.watermarkOf(_AycVenueA) == 260000000000
        && _WaterfallMark.watermarkOf(_AycVenueB) == 180000000000,
        "SCOPE: the venues marked at the 260,000 and 180,000 USDC the Allocator deployed");
}

// The start: 450,000 USDC of assets, 10,000 idle and the rest in two venues. Each venue is worth its watermark, can pay
// 130,000 and 100,000 USDC now, and reports zero as payable, as a Morpho V2 vault does.
function setupMvOnlyTogetherExample(env e) {
    setupMvOnlyTogetherScene(e);
    require(e.msg.value == 0, "SCOPE: fund is a library call of the core; its harness wrapper takes no ether");
    mvOnlyTogetherVenueRows();
    address token = _WaterfallMark.usdcToken();
    uint256 sA = _AycVenueA.stateCount();
    uint256 sB = _AycVenueB.stateCount();
    require(ghostERC20Balances128[token][_WaterfallMark] == 10000000000, "SCOPE: the core's idle USDC at 10,000");
    require(!_AycVenueA.refusesValuationAt(sA) && _AycVenueA.valuationAt(sA) == 260000000000
        && !_AycVenueB.refusesValuationAt(sB) && _AycVenueB.valuationAt(sB) == 180000000000,
        "SCOPE: both venues answer their value, equal to their watermark");
    require(!_AycVenueA.refusesWithdrawableAt(sA) && _AycVenueA.withdrawableAt(sA) == 0
        && !_AycVenueB.refusesWithdrawableAt(sB) && _AycVenueB.withdrawableAt(sB) == 0,
        "SCOPE: both venues report zero as payable, as a Morpho V2 vault does");
    require(_AycVenueA.payableAt(sA) == 130000000000 && _AycVenueB.payableAt(sB) == 100000000000
        && ghostERC20Balances128[token][_AycVenueA] == 130000000000
        && ghostERC20Balances128[token][_AycVenueB] == 100000000000,
        "SCOPE: borrowers hold the rest, so the venues can pay 130,000 and 100,000 USDC now");
}

// What the first venue answers once it has paid all it can: its value lower by the pull, and nothing left to pay.
function mvOnlyTogetherFirstVenueHasPaid() {
    // The state after one move, as the stand-in's unchecked counter steps.
    uint256 before = _AycVenueA.stateCount();
    uint256 s = before == max_uint256 ? 0 : require_uint256(before + 1);
    require(!_AycVenueA.refusesValuationAt(s) && _AycVenueA.valuationAt(s) == 130000000000
        && !_AycVenueA.refusesWithdrawableAt(s) && _AycVenueA.withdrawableAt(s) == 0
        && _AycVenueA.payableAt(s) == 0,
        "SCOPE: after a pull of 130,000 USDC the first venue is worth 130,000 and can pay nothing more now");
}
