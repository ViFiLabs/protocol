// ViFiFactory as the core and VifiKeeper reach it: a recorder returning ghost ids, a ghost genesis seed per id.

// SCOPE: one factory answers every call, the core's and the keeper's; nothing is keyed by the factory address
methods {
    // SAFE: a getter of an immutable; it never reverts.
    function _.vpammHook() external => ghostViFiFactoryVpammHook expect address UNRESOLVED;

    // ASSERT: the build refuses a parameter outside its bounds exactly as ViFiFactory.createCurrency does.
    // SAFE: its other refusals and the core's are drawn as one free verdict per build, a superset of the real ones
    // SCOPE: the id is a ghost per build, not keccak256 of the currency name; no consumer's rule compares two builds
    function _.createCurrency(ViFiFactory.CurrencyParams p) external with (env e)
        => createCurrencyViFiFactoryCVL(e, p) expect bytes32 UNRESOLVED;

    // SAFE: the seed is read only for the id the build just registered, whose row exists, so its reads do not refuse
    function _.seedAmounts(bytes32 id) external
        => seedAmountsViFiFactoryCVL(id) expect (uint256, uint256) UNRESOLVED;
}

// The vpAMM hook every currency's vpAMM key names (ViFiFactory.vpammHook).
persistent ghost address ghostViFiFactoryVpammHook;

// The factory's fee rate ceiling, i_maxGamma: nonzero and at most MAX_GAMMA (ViFiFactory constructor).
persistent ghost uint256 ghostViFiFactoryMaxGamma {
    // SAFE: the constructor refuses a zero ceiling and one above MAX_GAMMA = 5e16 (ViFiFactory.MAX_GAMMA)
    axiom ghostViFiFactoryMaxGamma != 0 && to_mathint(ghostViFiFactoryMaxGamma) <= 5 * 10^16;
}

// The fee and share bounds the factory refuses a currency outside of (ViFiFactory.createCurrency), on the values it
// copies into the registration: no vpAMM fee, gamma at most the ceiling, alphaBps at most MAX_ALPHA_BPS = 10000.
definition VIFI_FACTORY_FEES_IN_BOUNDS(uint24 vpammFee, uint256 gamma, uint256 alphaBps) returns bool =
    vpammFee == 0 && gamma <= ghostViFiFactoryMaxGamma && to_mathint(alphaBps) <= 10000;

// Every bound the factory checks on its parameters (ViFiFactory.createCurrency): amplification in (0, MAX_SSAMM_A =
// 1000000), no ssAMM fee, and the fee and share bounds above.
definition VIFI_FACTORY_PARAMS_IN_BOUNDS(ViFiFactory.CurrencyParams p) returns bool =
    p.ssammA != 0 && to_mathint(p.ssammA) < 1000000 && p.ssammFee == 0
    && VIFI_FACTORY_FEES_IN_BOUNDS(p.vpammFee, p.gamma, p.alphaBps);

// The id each build returns, by build number.
persistent ghost mapping(mathint => bytes32) ghostViFiFactoryCurrencyId;

// Whether a build refuses, by build number. Free: the factory's checks read hooks, a rate source and the core.
persistent ghost mapping(mathint => bool) ghostViFiFactoryCreateRefuses;

// The genesis seed per registered id: the Issuer's fiat, WAD, and the rwaFiat that pairs it in the token's decimals.
persistent ghost mapping(bytes32 => uint256) ghostViFiFactorySeedWF;

persistent ghost mapping(bytes32 => uint256) ghostViFiFactorySeedRwaAmount;

// What the builds were asked: the count, and the caller, issuer, provision and rwaFiat of the latest.
persistent ghost mathint ghostViFiFactoryCreateCalls {
    init_state axiom ghostViFiFactoryCreateCalls == 0;
    // SAFE: a count of calls is never negative
    axiom ghostViFiFactoryCreateCalls >= 0;
}

persistent ghost address ghostViFiFactoryLastCaller;

persistent ghost address ghostViFiFactoryLastIssuer;

persistent ghost uint256 ghostViFiFactoryLastProvision;

persistent ghost address ghostViFiFactoryLastRwaFiat;

function createCurrencyViFiFactoryCVL(env e, ViFiFactory.CurrencyParams p) returns bytes32 {
    mathint build = ghostViFiFactoryCreateCalls;
    if (!VIFI_FACTORY_PARAMS_IN_BOUNDS(p)) {
        revert(
            "AmplificationOutOfRange/ssAMMFeeUnsupported/vpAMMFeeUnsupported/FeeRateOutOfRange/AlphaShareOutOfRange");
    }
    if (ghostViFiFactoryCreateRefuses[build]) {
        revert("the factory or the core refuses the currency");
    }
    ghostViFiFactoryCreateCalls = build + 1;
    ghostViFiFactoryLastCaller = e.msg.sender;
    ghostViFiFactoryLastIssuer = p.issuer;
    ghostViFiFactoryLastProvision = p.provision;
    ghostViFiFactoryLastRwaFiat = p.rwaFiat;
    bytes32 id = ghostViFiFactoryCurrencyId[build];
    onRegisterViFiFactoryCVL(e, id, p);
    return id;
}

// What the registration does to the core. Here the core is left as it was; a scene running the core as a model
// overrides this to redraw what the keeper reads back (navL across genesis, the registered row of id).
function onRegisterViFiFactoryCVL(env e, bytes32 id, ViFiFactory.CurrencyParams p) {
    ghostViFiFactoryNeutralRegistrations = ghostViFiFactoryNeutralRegistrations + 1;
}

// How many builds left the core as it was.
persistent ghost mathint ghostViFiFactoryNeutralRegistrations {
    init_state axiom ghostViFiFactoryNeutralRegistrations == 0;
    // SAFE: a count of calls is never negative
    axiom ghostViFiFactoryNeutralRegistrations >= 0;
}

function seedAmountsViFiFactoryCVL(bytes32 id) returns (uint256, uint256) {
    return (ghostViFiFactorySeedWF[id], ghostViFiFactorySeedRwaAmount[id]);
}

// The shared vpAMM hook the factory was deployed with: the hook the registered vpAMM keys name.
function setupViFiFactory(address vpammHook) {
    require(vpammHook != 0,
        "SCOPE: the constructor admits only a hook whose address has the vpAMM permission bits (ViFiFactory)");
    require(ghostViFiFactoryVpammHook == vpammHook,
        "TRUSTED: the registered vpAMM key names the factory's hook, which _checkKeys compared at registration");
    require(ghostViFiFactoryCreateCalls == 0 && ghostViFiFactoryNeutralRegistrations == 0,
        "SAFE: the model's own call counts, zero at a rule's start");
}

// The factory's checks and computation before it calls registerCurrency(id, c, g, thetaMin), on the inputs a rule
// passes: the fee and share bounds, a nonzero genesis rate and g built from the parameters it copies into c.
function requireRegistrationViFiFactoryCVL(DataTypes.Currency c, GenesisMath.Genesis g) {
    require(VIFI_FACTORY_FEES_IN_BOUNDS(c.vpammKey.fee, c.gamma, c.alphaBps),
        "TRUSTED: the factory refuses a vpAMM fee, gamma over its cap, alphaBps over 10000 (ViFiFactory)");
    require(c.ssammKey.fee == 0 && c.varqKey.fee == 0,
        "TRUSTED: the factory opens the ssAMM and VARQ pools at the fee zero constants (ViFiFactory)");
    require(c.genesisOr != 0,
        "TRUSTED: the factory refuses a zero or stale rate and copies it to genesisOr (ViFiFactory.createCurrency)");
    requireGenesisViFiFactoryCVL(c.provision, c.genesisOr, c.premium, c.buffer, g);
}

// GenesisMath.construct(provision * 1e12, oR, iR, zeta) as ViFiFactory.createCurrency calls it, its refusals excluded
// (ZeroPremium, the checked multiply and subtraction, ZeroPoolLeg, Infeasible): the factory then registers nothing.
function requireGenesisViFiFactoryCVL(uint256 provision, uint256 oR, uint256 iR, uint256 zeta, GenesisMath.Genesis g) {
    mathint wad = 10^18;
    mathint provisionWad = to_mathint(provision) * 10^12;
    require(provisionWad <= max_uint256 && iR != 0
        && to_mathint(zeta) <= wad && to_mathint(oR) + to_mathint(iR) <= max_uint256,
        "TRUSTED: the factory refuses a zero premium, buffer over one and an overflowing sum (GenesisMath.construct)");
    require(to_mathint(g.xR) == (wad - zeta) * provisionWad / wad
        && to_mathint(g.f0) == to_mathint(g.xR) * oR / wad
        && to_mathint(g.yF) == iR * to_mathint(g.xR) / wad
        && to_mathint(g.wF) == (10^17 * provisionWad / wad) * (to_mathint(oR) + to_mathint(iR)) / wad
        && to_mathint(g.cU) == zeta * provisionWad / wad,
        "TRUSTED: the factory registers GenesisMath.construct's genesis (ViFiFactory, GenesisMath)");
    require(g.yF != 0 && to_mathint(g.yF) + to_mathint(g.wF) <= to_mathint(g.f0)
        && to_mathint(g.zF) == to_mathint(g.f0) - to_mathint(g.yF) - to_mathint(g.wF),
        "TRUSTED: the factory refuses a zero vpAMM leg and infeasible premium, parks the rest (GenesisMath.construct)");
}

// The seed the factory reports for id: recomputed from the registered parameters, so the Issuer's fiat of the genesis
// g, and the rwaFiat pairing it at the rwaFiat leg's frozen scale, rounded up (ViFiFactory.seedAmounts).
function requireSeedAmountsViFiFactoryCVL(bytes32 id, GenesisMath.Genesis g, uint256 rwaScale) {
    require(rwaScale != 0, "SAFE: a frozen scale is 10 ** (18 - decimals), never zero (ssAMMHook.wadScale)");
    require(ghostViFiFactorySeedWF[id] == g.wF,
        "TRUSTED: seedAmounts recomputes the genesis from registered parameters, g's inputs (ViFiFactory)");
    require(to_mathint(ghostViFiFactorySeedRwaAmount[id]) == (to_mathint(g.wF) + rwaScale - 1) / rwaScale,
        "TRUSTED: the rwaFiat seed is the Issuer's fiat over the rwaFiat scale, rounded up (ViFiFactory)");
}
