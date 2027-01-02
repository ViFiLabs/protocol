// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {IRegistry} from "src/interfaces/core/IRegistry.sol";
import {Vm} from "@forge-std/Vm.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {AccessManager} from "@openzeppelin/contracts/access/manager/AccessManager.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {IHookBeacon} from "src/interfaces/IHookBeacon.sol";
import {IHookLogic} from "src/interfaces/IHookLogic.sol";
import {Token24} from "./ssAMMHook.t.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {newOracleGate} from "test/utils/OracleCoreStub.sol";

/// @dev A rate source for funding math tests that need to move the accepted rate and freshness.
contract ControlledRateSource is IRateSource {
    bytes32 public currencyId;
    uint256 internal r;
    bool internal stale;

    constructor(string memory currencyName, uint256 r_) {
        currencyId = keccak256(bytes(currencyName));
        r = r_;
    }

    function setRate(uint256 r_) external {
        r = r_;
    }

    function setStale(bool stale_) external {
        stale = stale_;
    }

    /// @dev Answers only for its own currency, so a core that passed the wrong id reads zero.
    function rate(bytes32 id) external view returns (uint256) {
        return id == currencyId ? r : 0;
    }

    function isBound(bytes32 id) external view returns (bool) {
        return id == currencyId;
    }

    function isStale(bytes32 id) external view returns (bool) {
        return id != currencyId || stale;
    }

    /// @dev Moves its rate at once, so nothing is ever pending.
    function isPending(bytes32) external pure returns (bool) {
        return false;
    }
}

/// @dev An 18-decimal fiat leg: the case where the ssAMM's decimal gap CLOSES. Every other
/// fiat leg in this suite is 6-dp cNGN, which is exactly what makes the factory's
/// `decimals()` read indistinguishable from a hard-coded `1e6` — with both legs at 18 dp,
/// value parity IS unit parity and the pool must open at `1 << 96` instead. Nothing needs to
/// be minted: `createCurrency` reads the leg's decimals and names it in a `PoolKey`, and
/// never moves a unit of it.
/// @dev The 24-decimal counterpart is `Token24`, imported from `ssAMMHook.t.sol` rather than
/// redeclared — one definition of a token whose only content is a wrong `decimals()`.
contract Fiat18 is ERC20 {
    constructor() ERC20("ViFi Fiat Eighteen", "F18") {}
}

/// @dev A fiat leg that answers the hook and the factory differently. Not a plausible
/// token — it IS the disagreement, made observable. `ssAMMHook` owns the derivation of
/// `10 ** (18 - decimals)`, and the factory used to re-derive that same factor twice from a
/// live read of its own: once to price the pool at value parity, once to size the Issuer's
/// genesis seed. Three derivations of one number, none checked against the others, with the
/// agreement asserted only in a comment. This token is what makes the other two disagree
/// with the hook's.
/// @dev Answers on `msg.sender` rather than on a read COUNTER, deliberately: which of a
/// pool's two legs `beforeInitialize` reads first depends on the FT/fiat address ordering,
/// which is a property of the factory's CREATE nonce, so a counter would key the flip to
/// something this test cannot choose.
/// @dev A mutable `decimals()` is not only adversarial. It is what an upgradeable fiat token
/// is, and it is the exact risk the hook's freeze exists to absorb — see `ssAMMHook.wadScale`
/// and `wadScales`.
contract TwoFacedFiat is ERC20 {
    address internal immutable trusted;

    constructor(address trusted_) ERC20("ViFi Two Faced", "TF2") {
        trusted = trusted_;
    }

    function decimals() public view override returns (uint8) {
        return msg.sender == trusted ? 6 : 8;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @notice `ViFiFactory.createCurrency` against the rented stack. The headline property is
/// CM section 5.8 Definition 10's seeding rule — the vpAMM opens at the PARALLEL price
/// `rho = I_R`, not at `O_R` — which every assertion in
/// `test_createCurrency_opensThevpAMMAtTheParallelPrice` exists to pin.
/// @dev v4-core's `Currency` is aliased to `V4Currency` here for the same reason it is in
/// `MetaVifi.sol`: `DataTypes.Currency` is the registry entry and both types appear below.
contract FactoryTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    address internal rateSource;

    // The float the LP funds before any currency is constructed. Sized so the WHOLE 100k
    // provision fits with room to spare, plus the 32 small ones the ssAMM ordering probe
    // may construct alongside it.
    // @dev RAISED FROM 100k WHEN THE AIRLOCK SPLIT LANDED, and raised rather than the
    // provision being cut: genesis commits `(1-zeta)` to escrow AND `zeta` to the hub now,
    // so the float has to cover `Delta^gen_U` and not half of it. The provision is what had
    // to be preserved here.
    uint256 internal constant GENESIS_FLOAT = 300_000e6;

    // Delta^gen_U, USDC 6 dp, and the same number in WAD for GenesisMath.
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PROVISION_WAD = PROVISION * 1e12;

    // zeta, the buffer fraction.
    uint256 internal constant BUFFER = 0.5e18;

    // I_R, the declared parallel premium, WAD. 5% of O_R, derived off-chain and NOT from
    // the core: O_R is the fixture gate's genesis rate, NGN_GENESIS_RATE =
    // 1333013410114905755951, so I_R = O_R / 20 = 66650670505745287797. Pinning it as a
    // literal is what makes `rho == I_R` a check against a number computed by a different
    // tool, rather than against the same expression the factory evaluated.
    uint256 internal constant PREMIUM = 66650670505745287797;

    // A second currency's provision, small enough that several fit inside GENESIS_FLOAT
    // alongside the 100k one. Only the A^ss edge tests use it; they care about the
    // parameter, not the size of the genesis.
    uint256 internal constant SMALL_PROVISION = 1_000e6;

    // Registration-fixed at construction.
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // The two edges of the A^ss range the factory admits, `0 < A < 1_000_000` — the same
    // predicate Curve's own stableswap-ng pool enforces on `ramp_A`, probed on this fork.
    uint256 internal constant SSAMM_A_MIN = 1;
    uint256 internal constant SSAMM_A_MAX = 999_999;
    uint256 internal constant SSAMM_A_CEILING = 1_000_000;

    // The three refusals a hook beacon and a hook behind it add, as bytes rather than the symbols.
    bytes4 internal constant HOOK_NOT_PROXY = bytes4(keccak256("Factory__HookNotProxy(address)"));
    bytes4 internal constant BEACON_METAVIFI_MISMATCH =
        bytes4(keccak256("Factory__BeaconMetaVifiMismatch(address,address,address)"));
    bytes4 internal constant HOOK_PERMISSIONS_MISMATCH =
        bytes4(keccak256("Factory__HookPermissionsMismatch(address,uint160,uint160)"));
    bytes4 internal constant BEACON_KIND_MISMATCH =
        bytes4(keccak256("Factory__BeaconKindMismatch(address,uint8,uint8)"));

    // Factory__AmplificationMismatch(uint256 signed, uint256 hook), as bytes rather than the symbol.
    bytes4 internal constant AMPLIFICATION_MISMATCH =
        bytes4(keccak256("Factory__AmplificationMismatch(uint256,uint256)"));

    // The ssAMM pool key's two inert fields, RESTATED here rather than read off the
    // factory: a test that asked the contract for the constants it is being checked
    // against would agree with it however wrong they were.
    uint24 internal constant SSAMM_POOL_FEE = 0;
    int24 internal constant SSAMM_TICK_SPACING = 1;

    // The ssAMM's opening price, both ways up. v4 prices amount1/amount0 in RAW units, so
    // value parity between an 18-dp FT and a 6-dp fiat leg is a raw ratio of 1e-12 or 1e12,
    // never 1 — and both roots are exact: sqrt(2^192 / 1e12) = 2^96 / 1e6 and
    // sqrt(2^192 * 1e12) = 2^96 * 1e6. Written as literals computed from 2^96 by a
    // different tool, not through the factory's own mulDiv-then-sqrt path.
    uint160 internal constant SSAMM_PARITY_FT_FIRST = 79228162514264337593543; // floor(2^96 / 1e6)
    uint160 internal constant SSAMM_PARITY_FIAT_FIRST = 79228162514264337593543950336000000; // 2^96 * 1e6

    // 2^96, v4's encoding of a 1:1 price. Stands up the decoy pool in
    // test_registerCurrency_refusesAKeyThatNamesOtherTokens, and is the wrong answer the
    // ssAMM's own price is asserted against in test_createCurrency_opensThessAMMAtValueParity.
    uint160 internal constant SQRT_PRICE_1_TO_1 = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        factory = _deployFactory(meta);
        // `lp` stands in for the Task-9 float strategy, exactly as Genesis.t.sol does: the
        // vpAMM leg is drawn out of the float, so the float has to be fillable.
        meta.setVault(lp);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        _fillFloat(GENESIS_FLOAT);
    }

    /// @dev Fills the float through the bound strategy, the only route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev One mined hook per currency, because `BaseCustomCurve` binds a single `PoolKey`
    /// one-shot: the second currency in a test cannot reuse the first's. Every builder below
    /// mines its own for the same reason, and `_hookOf` is how a test gets it back.
    /// @dev Each also has an arm taking the hook OUTRIGHT, and every refusal test uses it.
    /// Mining ends in a CREATE2, and `vm.expectRevert` binds to the next call the test makes
    /// -- so a refusal test on the mining arm would arm its expectation against the hook
    /// DEPLOYMENT and never reach `createCurrency` at all. Measured: ten tests here failed
    /// exactly that way before the arms were split.
    function _create(uint256 provision, uint256 premium, uint256 buffer) internal returns (bytes32) {
        return _create(provision, premium, buffer, _deployHookFor(SSAMM_A));
    }

    function _create(uint256 provision, uint256 premium, uint256 buffer, ssAMMHook h) internal returns (bytes32) {
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: premium,
                buffer: buffer,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(h),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _createNgn() internal returns (bytes32) {
        return _create(PROVISION, PREMIUM, BUFFER);
    }

    function test_constructor_refusesAGateWithoutCode() public {
        address codelessGate = makeAddr("codeless gate");
        address beacon = factory.ssammBeacon();
        address varqs = factory.varqBeacon();
        address vpamms = address(_vpammBeaconFor(address(meta)));
        vm.expectRevert(Errors.Factory__OracleGateRequired.selector);
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), codelessGate, beacon, varqs, vpamms);
    }

    /// @dev A deployer writes a fee ceiling of zero, or one digit too many, in the config. Either factory is
    /// refused before it can admit a currency.
    function test_constructor_refusesAFeeCeilingOutOfRange() public {
        address gate = factory.oracleGate();
        address ssamms = factory.ssammBeacon();
        address varqs = factory.varqBeacon();
        address vpamms = address(_vpammBeaconFor(address(meta)));
        uint256[3] memory ceilings = [uint256(0), MAX_GAMMA + 1, MAX_GAMMA * 10];

        for (uint256 i = 0; i < ceilings.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(Errors.Factory__FeeCeilingOutOfRange.selector, ceilings[i]));
            new ViFiFactory(meta, ceilings[i], address(vpammDoor), gate, ssamms, varqs, vpamms);
        }

        // The compiled ceiling itself is admitted with the same wiring.
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, ssamms, varqs, vpamms);
    }

    /// @dev A beacon built for another core would deploy hooks that answer to that core.
    function test_constructor_refusesAnssammBeaconOfAnotherCore() public {
        address stub = address(_rentStub());
        address foreign = address(_ssammBeaconFor(stub));
        address gate = factory.oracleGate();
        address varqs = factory.varqBeacon();

        address vpamms = address(_vpammBeaconFor(address(meta)));
        vm.expectRevert(abi.encodeWithSelector(BEACON_METAVIFI_MISMATCH, foreign, stub, address(meta)));
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, foreign, varqs, vpamms);
    }

    /// @dev The flags tell one kind of hook from another: a beacon of this core and of the ssAMM's kind whose
    /// hooks would carry other permission bits is refused.
    function test_constructor_refusesAnssammBeaconWithOtherFlags() public {
        uint160 other = uint160(Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG);
        address logic = address(uint160(uint256(keccak256("flags logic")) << 14) | other);
        deployCodeTo(
            "test/utils/BeaconHookMocks.sol:MockHookLogic", abi.encode(meta, DataTypes.UpgradeKind.ssAMMHook), logic
        );
        HookBeacon beacon = new HookBeacon(address(meta), DataTypes.UpgradeKind.ssAMMHook, other, logic);
        address gate = factory.oracleGate();
        address varqs = factory.varqBeacon();

        address vpamms = address(_vpammBeaconFor(address(meta)));
        vm.expectRevert(abi.encodeWithSelector(HOOK_PERMISSIONS_MISMATCH, logic, other, _ssammHookFlags()));
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, address(beacon), varqs, vpamms);
    }

    /// @dev A beacon of this core whose hooks would carry the ssAMM's bits, but hold another kind's logic.
    function test_constructor_refusesAnssammBeaconOfAnotherKind() public {
        uint160 flags = _ssammHookFlags();
        address logic = address(uint160(uint256(keccak256("kind logic")) << 14) | flags);
        deployCodeTo(
            "test/utils/BeaconHookMocks.sol:MockSsammFlagsLogic",
            abi.encode(meta, DataTypes.UpgradeKind.VARQHook),
            logic
        );
        HookBeacon beacon = new HookBeacon(address(meta), DataTypes.UpgradeKind.VARQHook, flags, logic);
        address gate = factory.oracleGate();
        address varqs = factory.varqBeacon();

        address vpamms = address(_vpammBeaconFor(address(meta)));
        vm.expectRevert(
            abi.encodeWithSelector(
                BEACON_KIND_MISMATCH, address(beacon), DataTypes.UpgradeKind.VARQHook, DataTypes.UpgradeKind.ssAMMHook
            )
        );
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, address(beacon), varqs, vpamms);
    }

    /// @dev The same three checks stand in front of the VARQ beacon.
    function test_constructor_refusesAVARQBeaconOfAnotherCore() public {
        address stub = address(_rentStub());
        address logic = address(uint160(uint256(keccak256("foreign varq logic")) << 14) | Deploy.VARQ_HOOK_FLAGS);
        deployCodeTo(
            "test/utils/BeaconHookMocks.sol:MockVarqFlagsLogic", abi.encode(stub, DataTypes.UpgradeKind.VARQHook), logic
        );
        address foreign = address(Deploy.varqHookBeacon(stub, logic));
        address gate = factory.oracleGate();
        address ssamms = factory.ssammBeacon();

        address vpamms = address(_vpammBeaconFor(address(meta)));
        vm.expectRevert(abi.encodeWithSelector(BEACON_METAVIFI_MISMATCH, foreign, stub, address(meta)));
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, ssamms, foreign, vpamms);
    }

    function test_constructor_refusesTheSsammBeaconAsTheVARQBeacon() public {
        address gate = factory.oracleGate();
        address ssamms = factory.ssammBeacon();

        address vpamms = address(_vpammBeaconFor(address(meta)));
        vm.expectRevert(
            abi.encodeWithSelector(
                BEACON_KIND_MISMATCH, ssamms, DataTypes.UpgradeKind.ssAMMHook, DataTypes.UpgradeKind.VARQHook
            )
        );
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, ssamms, ssamms, vpamms);
    }

    function test_constructor_refusesAVARQBeaconWithOtherFlags() public {
        uint160 other = uint160(Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG);
        address logic = address(uint160(uint256(keccak256("varq flags logic")) << 14) | other);
        deployCodeTo(
            "test/utils/BeaconHookMocks.sol:MockHookLogic", abi.encode(meta, DataTypes.UpgradeKind.VARQHook), logic
        );
        HookBeacon beacon = new HookBeacon(address(meta), DataTypes.UpgradeKind.VARQHook, other, logic);
        address gate = factory.oracleGate();
        address ssamms = factory.ssammBeacon();

        address vpamms = address(_vpammBeaconFor(address(meta)));
        vm.expectRevert(abi.encodeWithSelector(HOOK_PERMISSIONS_MISMATCH, logic, other, Deploy.VARQ_HOOK_FLAGS));
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, ssamms, address(beacon), vpamms);
    }

    /// @dev The same checks stand in front of the vpAMM beacon.
    function test_constructor_refusesAvpAMMBeaconOfAnotherCore() public {
        address stub = address(_rentStub());
        address logic = address(uint160(uint256(keccak256("foreign vpamm logic")) << 14) | Deploy.VPAMM_HOOK_FLAGS);
        deployCodeTo("src/hooks/vpAMMHook.sol:vpAMMHook", abi.encode(stub), logic);
        address foreign = address(Deploy.vpammHookBeacon(stub, logic));
        address gate = factory.oracleGate();
        address ssamms = factory.ssammBeacon();
        address varqs = factory.varqBeacon();

        vm.expectRevert(abi.encodeWithSelector(BEACON_METAVIFI_MISMATCH, foreign, stub, address(meta)));
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, ssamms, varqs, foreign);
    }

    function test_constructor_refusesTheVARQBeaconAsTheVpammBeacon() public {
        address gate = factory.oracleGate();
        address ssamms = factory.ssammBeacon();
        address varqs = factory.varqBeacon();

        vm.expectRevert(
            abi.encodeWithSelector(
                BEACON_KIND_MISMATCH, varqs, DataTypes.UpgradeKind.VARQHook, DataTypes.UpgradeKind.vpAMMHook
            )
        );
        new ViFiFactory(meta, MAX_GAMMA, address(vpammDoor), gate, ssamms, varqs, varqs);
    }

    function test_createCurrency_requiresAFreshAdmissionOnTheGate() public {
        ViFiFactory.CurrencyParams memory p = ViFiFactory.CurrencyParams({
            currencyName: "REQ",
            rwaFiat: Addresses.CNGN,
            rateSource: address(0),
            issuer: issuer,
            provision: SMALL_PROVISION,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: SSAMM_FEE,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: VPAMM_FEE,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
        vm.expectRevert(Errors.Factory__OracleGateRequired.selector);
        _admit(p);

        p.rateSource = address(new ControlledRateSource("REQ", NGN_GENESIS_RATE));
        vm.expectRevert(Errors.Factory__OracleGateRequired.selector);
        vm.prank(address(keeper));
        factory.createCurrency(p);

        OracleGate foreign = newOracleGate(address(new AccessManager(address(this))));
        bytes32 id = keccak256("REQ");
        foreign.registerCurrency(
            id, NGN_GENESIS_RATE, DataTypes.OracleGuardParams(1_000, 2_500, 1 days, 1 days, 3 days)
        );
        foreign.bindProofRequest(
            id,
            DataTypes.RateProofRequestParams(
                address(this),
                DataTypes.SourceDateFormat.MonthNameDayYear,
                7 days,
                "https://test.example/",
                keccak256("fixture")
            )
        );
        p.rateSource = address(foreign);
        vm.expectRevert(Errors.Factory__OracleGateRequired.selector);
        vm.prank(address(keeper));
        factory.createCurrency(p);

        p.rateSource = rateSource; // The chain's gate, which has not admitted REQ yet.
        vm.expectRevert(Errors.Factory__OracleGateRequired.selector);
        _admit(p);

        // Admitted at a fresh rate but with no proof request bound: no proof could ever move it.
        p.currencyName = "UNB";
        oracleGate.registerCurrency(
            keccak256("UNB"), NGN_GENESIS_RATE, DataTypes.OracleGuardParams(1_000, 2_500, 1 days, 1 days, 3 days)
        );
        vm.expectRevert(Errors.Factory__ProofRequestUnbound.selector);
        _admit(p);

        // Admitted but stale: the fixture guard's tauStale is 3 days.
        p.currencyName = "OLD";
        p.rateSource = _gateFor("OLD");
        vm.warp(block.timestamp + 3 days + 1);
        vm.expectRevert(Errors.Factory__OracleGateRequired.selector);
        _admit(p);

        p.currencyName = "REQ";
        p.rateSource = _gateFor("REQ");
        assertEq(factory.oracleGate(), p.rateSource);
        assertEq(address(meta.currency(_admit(p)).rateSource), p.rateSource);
    }

    function _poolId(bytes32 id) internal view returns (PoolId) {
        return PoolIdLibrary.toId(meta.currency(id).vpammKey);
    }

    /// @dev The currency's vpAMM reserves on the hook's ledger, redemption tokens then fiat, WAD.
    function _vpammReserves(bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(id);
        (xR, yF) = VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
    }

    /// @dev The registry stores the ssAMM as a full `PoolKey`, mirroring `vpammKey`, so the
    /// `PoolId` the hook's ledger is keyed by is derived here rather than stored.
    function _ssammId(DataTypes.Currency memory c) internal pure returns (PoolId) {
        return PoolIdLibrary.toId(c.ssammKey);
    }

    /// @dev A currency that differs from `_createNgn`'s only in its currencyName and its A^ss.
    /// The registry id is `keccak256(currencyName)`, so a second currency needs its own; the
    /// provision is the small one because these tests are about the parameter, not the
    /// genesis, and several have to fit inside one float.
    function _createWithA(string memory currencyName, uint256 a) internal returns (bytes32) {
        return _createWithA(currencyName, a, _deployHookFor(a));
    }

    /// @dev The A^ss the FACTORY is handed and the A^ss the hook was MINED at are separate
    /// arguments here, and the refusal tests need them to differ: `_deployHookFor(0)` cannot
    /// deploy at all -- `ssAMMHook`'s own initialize refuses a zero amplification -- so a test
    /// of the factory's range check has to hand a valid hook and an invalid parameter.
    function _createWithA(string memory currencyName, uint256 a, ssAMMHook h) internal returns (bytes32) {
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(currencyName, rateSource),
                issuer: issuer,
                provision: SMALL_PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: a,
                ssammFee: SSAMM_FEE,
                ssammHook: address(h),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev A currency built against a rate source the test controls, so `O_R` can be moved
    /// after `createCurrency`, under `seedAmounts`. `PREMIUM` is not reused: `I_R` has to sit under Proposition 7(iii)'s ceiling
    /// against THIS `O_R`, so both are passed together.
    function _createWithRate(string memory currencyName, address rateSource_, uint256 premium)
        internal
        returns (bytes32)
    {
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource_,
                issuer: issuer,
                provision: SMALL_PROVISION,
                premium: premium,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev A currency whose ssAMM counter leg is something other than cNGN. Only the
    /// decimal-gap tests use it; `createCurrency` never moves a unit of `rwaFiat`, so the
    /// leg needs no balance and no minting.
    function _createWithFiat(string memory currencyName, address rwaFiat) internal returns (bytes32) {
        return _createWithFiat(currencyName, rwaFiat, _deployHookFor(SSAMM_A));
    }

    /// @dev The same currency on a hook the caller already holds. Only
    /// `test_createCurrency_pricesAndSeedsOnTheScaleTheHookFroze` needs it: its fiat leg
    /// answers `decimals()` differently to the hook than to anyone else, so the leg cannot be
    /// constructed until the hook it must recognise exists.
    function _createWithFiat(string memory currencyName, address rwaFiat, ssAMMHook h) internal returns (bytes32) {
        return _admit(_paramsWithFiat(currencyName, rwaFiat, h));
    }

    /// @dev Builds the params, gate included, so a revert test can arm `expectRevert` after it.
    function _paramsWithFiat(string memory currencyName, address rwaFiat, ssAMMHook h)
        internal
        returns (ViFiFactory.CurrencyParams memory)
    {
        return ViFiFactory.CurrencyParams({
            currencyName: currencyName,
            rwaFiat: rwaFiat,
            rateSource: _rateSourceFor(currencyName, rateSource),
            issuer: issuer,
            provision: SMALL_PROVISION,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: SSAMM_FEE,
            ssammHook: address(h),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: VPAMM_FEE,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
    }

    /// @dev A currency on a hook the caller names outright, valid or not. The permission-bit
    /// and already-bound refusals are the only tests that want one: every other builder mines
    /// its own and there is no way to reach those two branches through them.
    function _createOnHook(string memory currencyName, address ssammHook) internal returns (bytes32) {
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(currencyName, rateSource),
                issuer: issuer,
                provision: SMALL_PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: ssammHook,
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev The hook that prices `id`'s ssAMM. One hook serves one pool now, so "the hook" is
    /// a property of the CURRENCY rather than of this fixture — read off the registered key,
    /// which `MetaVifi.registerCurrency` will only store if the hook itself is bound to it.
    /// @dev The Issuer's genesis seed in a counter leg other than cNGN (D116): `createCurrency`
    /// pulls it inside its lock, so the Issuer holds it and has approved Permit2 beforehand.
    function _fundIssuer(address rwaFiat) internal {
        deal(rwaFiat, issuer, 1e30, true);
        _approvePermit2(issuer, rwaFiat);
    }

    function _hookOf(bytes32 id) internal view returns (ssAMMHook) {
        return ssAMMHook(address(meta.currency(id).ssammKey.hooks));
    }

    /// @dev The ssAMM's key as this test believes it should be: the two legs sorted by
    /// address, the hook, and the two constants restated above. Comparing its `PoolId`
    /// against the registry's is what pins all four at once — a transposed pair, a
    /// different hook or a different constant is a different hash.
    function _expectedssAMMKey(address ft, ssAMMHook h) internal pure returns (PoolKey memory) {
        (V4Currency c0, V4Currency c1) = address(ft) < Addresses.CNGN
            ? (V4Currency.wrap(ft), V4Currency.wrap(Addresses.CNGN))
            : (V4Currency.wrap(Addresses.CNGN), V4Currency.wrap(ft));
        return PoolKey({
            currency0: c0,
            currency1: c1,
            fee: SSAMM_POOL_FEE,
            tickSpacing: SSAMM_TICK_SPACING,
            hooks: IHooks(address(h))
        });
    }

    /// @dev THE HEADLINE PROPERTY. `rho == I_R` is Definition 10's seeding rule
    /// `Y_F = I_R * X_R` read back out of Uniswap; `P_R == O_R` is the supply ratio
    /// `S_F/S_R` falling out of the mint; `D == FMR` is the two together. Seeding at `O_R`
    /// instead makes the first assertion read ~1333 against ~66.65 and the third read
    /// `2*O_R` against `FMR`, measured by mutation.
    function test_createCurrency_opensThevpAMMAtTheParallelPrice() public {
        bytes32 id = _createNgn();
        assertApproxEqRel(_rho(meta, id), PREMIUM, 1e15, "rho == I_R, not O_R");
        assertApproxEqRel(_pR(meta, id), _oR(meta, id), 1e15, "P_R == O_R from the token supplies");
        assertApproxEqRel(_dMark(meta, id), _oR(meta, id) + PREMIUM, 1e15, "D == FMR");
    }

    /// @dev `rho == I_R` alone does NOT pin the pool's orientation: `_sqrtPriceX96` and
    /// `rho(id)` branch on the same `ftIsCurrency0`, so flipping BOTH leaves the equality
    /// intact while the pool quotes the reciprocal. These two assertions are what reject
    /// that upside-down pool, and neither is derived from the factory's own helper: the
    /// ordering is read off the two token contracts' addresses, and the tick's SIGN follows
    /// from `I_R` being far above 1 in raw 18-dp units (so FT-as-currency0 quotes
    /// `1/I_R < 1`, tick < 0, and RT-as-currency0 quotes `I_R > 1`, tick > 0).
    function test_createCurrency_pricesThevpAMMRightWayUp() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);

        assertEq(c.ftIsCurrency0, address(c.ft) < address(c.rt), "ordering discovered, not assumed");
        assertEq(
            V4Currency.unwrap(c.vpammKey.currency0),
            address(c.ft) < address(c.rt) ? address(c.ft) : address(c.rt),
            "currency0 is the lower address"
        );

        int24 tick = TickMath.getTickAtSqrtPrice(VpammReads.sqrtPriceX96(c.vpammKey));
        if (c.ftIsCurrency0) {
            assertLt(tick, 0, "FT first: the pool must quote USD per NGN, below 1");
        } else {
            assertGt(tick, 0, "RT first: the pool must quote NGN per USD, above 1");
        }
    }

    /// @dev Definition 10's ledger split: `F_0 = Y_F + W_F + Z_F`, with `Y_F` in the pool,
    /// `W_F` seeded into the ssAMM for the Issuer (D116) and `Z_F` parked on the core. All four are asserted, so an
    /// implementation that mints the right total but routes any leg to the wrong holder
    /// fails.
    ///
    /// The pool leg and the parked leg are exact: genesis deposits the construction's amounts into the hook's
    /// ledger whole, so the pool holds `Y_F` and `X_R` to the wei and the rest of the mint is parked.
    function test_createCurrency_seedsTheIssuerLegAndParksTheRest() public {
        bytes32 id = _createNgn();
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, _oR(meta, id), PREMIUM, BUFFER);
        DataTypes.Currency memory c = meta.currency(id);

        // v4 is a singleton that custodies every pool's tokens, and this FT was deployed by
        // this call, so its PoolManager balance is this currency's two pools: the vpAMM's leg,
        // and the ssAMM's, which the hook holds as an ERC-6909 claim.
        uint256 seeded =
            IPoolManager(Addresses.POOL_MANAGER).balanceOf(address(c.ssammKey.hooks), uint256(uint160(address(c.ft))));
        uint256 pooled = c.ft.balanceOf(Addresses.POOL_MANAGER) - seeded;
        uint256 parked = c.ft.balanceOf(address(meta));

        assertEq(c.ft.totalSupply(), g.f0, "F_0 minted in full");
        assertEq(seeded, g.wF, "W_F seeded into the ssAMM for the Issuer (D116)");
        assertEq(c.ft.balanceOf(issuer), 0, "and none of it loose with the Issuer");
        assertEq(pooled + parked + seeded, g.f0, "F_0 splits three ways and nothing leaks");
        assertEq(pooled, g.yF, "Y_F is the pool leg");
        assertEq(parked, g.zF, "Z_F parked on the core");
        // Definition 10's seeding rule stated in the LEDGER rather than in the price: the hook's deposit takes
        // `Y_F` and `X_R` whole, so the pool holds exactly the construction's amounts and none of the reserve
        // leg is stranded on the core.
        assertEq(c.rt.balanceOf(Addresses.POOL_MANAGER), g.xR, "X_R is consumed whole, not stranded on the core");
    }

    /// @dev The vpAMM reserves are the hook's ledger entry for the pool, seeded at genesis.
    /// @dev Also pins the float accounting: aU falls by exactly the entry's books less the Issuer's
    /// stake, and the only USDC that moves is that stake, onto the core. `navL()` now books what that draw bought —
    /// `test_navL_sumsEveryRegisteredCurrency` here is where the sum over `currencyIds` is
    /// pinned. The residual that `navL()` does not book was measured in
    /// `FloatStrategy.t.sol`, which went with the Yearn strategy; `B_U` is outside `N` by
    /// Proposition 9, so what is left to assert is that both public reads project from the
    /// same internal sum, which the test below now also pins.
    function test_createCurrency_seedsThevpAMMReservesOnTheHookLedger() public {
        uint256 aUBefore = meta.aU();
        bytes32 id = _createNgn();
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, _oR(meta, id), PREMIUM, BUFFER);

        (uint256 poolXR, uint256 poolYF) = _vpammReserves(id);
        assertGt(poolXR, 0, "the hook ledger holds redemption tokens for the pool");
        assertGt(poolYF, 0, "and fiat");

        assertEq(
            aUBefore - meta.aU(),
            (g.xR + g.cU) / 1e12 - GenesisMath.issuerUsdc(PROVISION),
            "aU falls by U_vifi: the (1-zeta) mint leg plus the zeta buffer, less the Issuer's tenth"
        );
        assertEq(_cU(meta, id), g.cU / 1e12, "and the buffer half of it is the convergence purse, not the mint leg");
        assertEq(
            IERC20(Addresses.USDC).balanceOf(address(meta)),
            GENESIS_FLOAT + GenesisMath.issuerUsdc(PROVISION),
            "the only USDC that moved is the Issuer's stake"
        );
        assertEq(meta.currency(id).rt.totalSupply(), g.xR, "X_R = S_R, all of it minted");
    }

    /// @dev The ledger holds exactly the genesis amounts: a route that offered the pool different
    /// amounts, or sized the entry off a different price, would still be non-zero.
    function test_createCurrency_seedsTheVpammReservesWithTheGenesisAmounts() public {
        bytes32 id = _createNgn();
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, _oR(meta, id), PREMIUM, BUFFER);
        (uint256 poolXR, uint256 poolYF) = _vpammReserves(id);
        assertEq(poolXR, g.xR, "the redemption leg is the whole X_R minted");
        assertEq(poolYF, g.yF, "and the fiat leg is the genesis Y_F");
    }

    /// @dev The core pays the pool exactly what the mint costs, so the parked books are what
    /// it minted less what settlement took; R that `S_R = X_R + Z_R` has no term for, or fiat
    /// that `Z_F` does not count, would show up here as a ledger that disagrees with a balance.
    function test_createCurrency_booksTheParkedBooksAtTheCoresBalances() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);

        // Z_R and Z_F are what the core minted minus what settlement actually took, so they
        // must equal what the core physically still holds, to the wei.
        assertEq(c.zR, c.rt.balanceOf(address(meta)), "Z_R is the R the core holds");
        assertEq(c.zF, c.ft.balanceOf(address(meta)), "Z_F is the fiat the core holds");
        // And the R partition closes over the two locations canon names, with nothing left
        // over for the periphery to be holding.
        assertEq(c.rt.totalSupply(), c.rt.balanceOf(Addresses.POOL_MANAGER) + c.zR, "S_R = X_R + Z_R, and nowhere else");
    }

    /// @dev Genesis converts `X_R` of float into three claims: the position, the `Z_F` parked on the
    /// core, and the `W_F` seeded for the Issuer. The vault owns the first two. `W_F` is the Issuer's
    /// G-book leg, paid for by `U_issuer` and not by the float, so `navL()` does not fall. The
    /// magnitude is pinned too, so a `W_F` that computed to zero would not pass: `V_F(W_F)` is
    /// `iota*Delta^gen_U`, with the rate cancelling.
    function test_navL_doesNotFallAcrossGenesis() public {
        uint256 navBefore = meta.navL();
        bytes32 id = _createNgn();
        GenesisMath.Genesis memory g =
            GenesisMath.construct(PROVISION_WAD, meta.currency(id).genesisOr, PREMIUM, BUFFER);
        uint256 issuerLeg = Math.mulDiv(g.wF, 1e18, _dMark(meta, id)) / 1e12;

        emit log_named_uint("navL() before the construction", navBefore);
        emit log_named_uint("navL() after ", meta.navL());
        emit log_named_uint("V_F(W_F), the Issuer's leg", issuerLeg);

        assertApproxEqAbs(meta.navL(), navBefore, 1, "navL does not fall: the Issuer pays for W_F");
        assertApproxEqAbs(issuerLeg, GenesisMath.issuerUsdc(PROVISION), 1, "and V_F(W_F) is the Issuer's U_issuer");
    }

    /// @dev `navL()` enumerates `currencyIds`, so the sum has to hold for MORE than one
    /// entry. Two currencies, each with its own FT/RT pair and its own vpAMM pool, and the
    /// expected contribution of each is reconstructed from that currency's own genesis
    /// numbers and its own `FMR` — a navL() that summed one term twice, or read the wrong
    /// entry's `D`, or credited every parked book to `currencyIds[0]`, lands on a different
    /// number than either. The two provisions differ by two orders of magnitude precisely
    /// so that no such confusion produces the right total by accident.
    function test_navL_sumsEveryRegisteredCurrency() public {
        bytes32 first = _createNgn();
        bytes32 second = _createWithA("NGN2", SSAMM_A);

        assertEq(meta.currencyIds(0), first, "both ids are enumerable");
        assertEq(meta.currencyIds(1), second, "in registration order");
        assertTrue(
            PoolId.unwrap(_poolId(first)) != PoolId.unwrap(_poolId(second)),
            "each currency's position sits in its own pool, so the sum cannot double-count"
        );

        uint256 expected =
            meta.aU() + _expectedBook(first, PROVISION_WAD) + _expectedBook(second, SMALL_PROVISION * 1e12);
        assertApproxEqAbs(meta.navL(), expected, 2, "navL is the float plus every registry currency's whole L-book");
        assertGt(meta.navLP(second), 0, "and the smaller currency's position is marked, not skipped");
        assertTrue(
            _expectedBook(first, PROVISION_WAD) != _expectedBook(second, SMALL_PROVISION * 1e12),
            "the two contributions are unequal, so neither can stand in for the sum"
        );
    }

    /// @dev What one registered currency contributes to `navL()`: `V_R(X_R) + V_F(Y_F)`,
    /// which at genesis is `2*Y_F/D`, plus the two parked marks `V_F(Z_F) + V_R(Z_R)`, plus
    /// the hub `H_U` at par.
    /// @dev THE HUB TERM IS OUTSIDE THE `1e12` FLOOR AND THAT IS NOT A CONVENIENCE. `H_U` is
    /// already USDC 6 dp — dollars, not fiat or redemption tokens — so it neither divides by
    /// `D` nor truncates. Folding it in with the WAD marks would divide the buffer by 1e12
    /// and this reconstruction would agree with a `navL()` that had lost the whole bucket.
    /// @dev It is `g.cU` rather than `c.hU`, for the same reason `D` is rebuilt here rather
    /// than read off `dMark(id)`: an expected value taken off the entry the core wrote is an
    /// expected value the core cannot disagree with.
    /// @dev `D` is built from the recorded `genesisOr` and the test's own `PREMIUM`, NOT
    /// from `dMark(id)`, and `rho` is `PREMIUM` rather than `rho(id)`: the core derives both
    /// from the token supplies and the pool's own price, so reusing them would agree with
    /// the core however wrong it was. `zF`/`zR` do come off the entry, because they are
    /// ledgers rather than formulas — what is checked of them here is the MARK applied to
    /// them, and `Mint.t.sol` pins the ledgers themselves against the tokens' own supplies.
    /// @dev One floor at the end, matching `navL()`'s own: it sums a currency's marks in
    /// WAD and truncates once, so flooring each term separately here would sit up to three
    /// units low.
    function _expectedBook(bytes32 id, uint256 provisionWad) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(provisionWad, c.genesisOr, PREMIUM, BUFFER);
        uint256 d = c.genesisOr + PREMIUM;
        return (Math.mulDiv(2 * g.yF, 1e18, d) + Math.mulDiv(c.zF, 1e18, d) + Math.mulDiv(c.zR, PREMIUM, d)) / 1e12
            + g.cU / 1e12;
    }

    /// @dev The G-book's venue is a Uniswap v4 pool
    /// carried by the ssAMM hook, not a Curve pool, so both of a currency's pools now live
    /// on one PoolManager and a single router can chain a swap across them.
    /// @dev The pool opens SEEDED, since the Issuer's genesis leg goes in within the same lock
    /// (D116), and it is the BOUND KEY that proves the hook was configured at all.
    /// There is no factory-gated `initializePool` any more: `poolManager.initialize` runs the
    /// hook's own `beforeInitialize`, which binds this key one-shot, so a factory that opened
    /// the v4 pool without a real hook leaves a pool nothing prices. `poolKey()` answering
    /// with this exact id is that configuration, read back.
    function test_createCurrency_opensThessAMMAsAV4Pool() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        ssAMMHook h = _hookOf(id);
        (uint256 r0, uint256 r1) = h.reserves();
        assertGt(r0 * r1, 0, "opened seeded, both legs: createCurrency funds it (D116)");
        assertEq(h.amplification(), SSAMM_A, "A^ss is this hook's own value");
        assertEq(
            PoolId.unwrap(PoolIdLibrary.toId(h.poolKey())),
            PoolId.unwrap(_ssammId(c)),
            "and the hook bound itself to exactly this pool"
        );
        assertGt(h.totalShares(), 0, "and with the Issuer's genesis claim outstanding");
    }

    /// @dev The ssAMM leg the genesis seed deposits into. The registry stores the whole key,
    /// so this compares `PoolId`s — the hash of every field at once, which is stronger than
    /// the `coins(0)`/`coins(1)` read-back it replaces, because the one equality pins the
    /// coin order, the hook and both key constants together. Transposed, the Issuer's seed
    /// would send FT into the rwaFiat slot and every downstream balance check would measure
    /// the wrong pair.
    function test_createCurrency_opensThessAMMPoolOnTheRegisteredCoins() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);

        PoolKey memory expected = _expectedssAMMKey(address(c.ft), _hookOf(id));
        assertEq(
            PoolId.unwrap(_ssammId(c)),
            PoolId.unwrap(PoolIdLibrary.toId(expected)),
            "the registered key is the FT/rwaFiat key carried by this hook"
        );
        // Named on the rented PoolManager, not merely hashed: a nonzero slot0 price is the
        // PoolManager's own answer that this id is an initialised pool.
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), _ssammId(c));
        assertGt(sqrtPriceX96, 0, "the pool is live on the rented PoolManager");

        assertEq(c.rwaFiat, Addresses.CNGN, "the registry records the counter leg");
        assertEq(c.issuer, issuer, "the registry records the Issuer");
    }

    /// @dev The decimal gap, which `1 << 96` gets wrong. v4 prices amount1/amount0 in RAW
    /// token units and the ssAMM's legs are 18 dp against 6 dp, so value parity is a raw
    /// ratio of 1e-12 (or 1e12 the other way up) — `1 << 96` would open the pool asserting
    /// that one WEI of FT is worth one whole unit of cNGN, twelve orders out.
    /// @dev Both expected prices are literals derived from 2^96 off-chain, not from the
    /// factory's own helper, and the ORIENTATION is not taken from the factory either: FT
    /// is CREATEd at a nonce-dependent address, so which leg sorts first is read off the
    /// two addresses. The tick's sign is the second, independent statement of the same
    /// fact — FT first means the pool quotes far below 1, so the tick is deeply negative.
    function test_createCurrency_opensThessAMMAtValueParity() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        bool ftFirst = address(c.ft) < Addresses.CNGN;

        (uint160 sqrtPriceX96, int24 tick,,) = StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), _ssammId(c));
        assertEq(
            sqrtPriceX96,
            ftFirst ? SSAMM_PARITY_FT_FIRST : SSAMM_PARITY_FIAT_FIRST,
            "the ssAMM opens at value parity across the 18-to-6 decimal gap"
        );
        assertTrue(sqrtPriceX96 != SQRT_PRICE_1_TO_1, "and emphatically not at the naive 1:1 price");
        if (ftFirst) {
            assertLt(tick, 0, "FT first: a whole FT buys 1e-12 raw units of fiat, far below 1");
        } else {
            assertGt(tick, 0, "fiat first: a whole fiat unit buys 1e12 raw units of FT, far above 1");
        }
    }

    /// @dev The mirror of the test above, and the reason its FT-first literal is not dead
    /// weight. Which leg sorts first is a property of the factory's CREATE nonce, so this
    /// fixture reaches only ONE of the two orderings and an error in the other literal
    /// would be invisible. Deploying currencies until the nonce lands the opposite ordering
    /// is how `Genesis.t.sol` and `ssAMMHook.t.sol` reach an ordering their own fixture
    /// does not take; there is no other way to choose a CREATE address.
    function test_createCurrency_opensThessAMMAtValueParityInTheOtherOrdering() public {
        // Up to 33 full constructions, each with its own gate admission and hook mine. This test is
        // about ordering, not gas, and the unoptimized coverage build would pass the test gas limit.
        vm.pauseGasMetering();
        bool fixtureFtFirst = address(meta.currency(_createNgn()).ft) < Addresses.CNGN;

        for (uint256 i = 0; i < 32; i++) {
            DataTypes.Currency memory c = meta.currency(this.createMirrorCurrency(i));
            bool ftFirst = address(c.ft) < Addresses.CNGN;
            if (ftFirst == fixtureFtFirst) continue;
            vm.resumeGasMetering();

            (uint160 sqrtPriceX96, int24 tick,,) =
                StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), _ssammId(c));
            assertEq(
                sqrtPriceX96,
                ftFirst ? SSAMM_PARITY_FT_FIRST : SSAMM_PARITY_FIAT_FIRST,
                "the other ordering opens at value parity too"
            );
            if (ftFirst) {
                assertLt(tick, 0, "FT first: a whole FT buys 1e-12 raw units of fiat, far below 1");
            } else {
                assertGt(tick, 0, "fiat first: a whole fiat unit buys 1e12 raw units of FT, far above 1");
            }
            return;
        }
        revert("no FT address sorted the other way in 32 currencies");
    }

    /// @dev A fresh call frame releases each hook search's memory before the next currency.
    function createMirrorCurrency(uint256 i) external returns (bytes32) {
        return _createWithA(string.concat("MIRROR", vm.toString(i)), SSAMM_A);
    }

    /// @dev The decimal READ, which the two tests above cannot see. Both of them pair the
    /// same 6-dp cNGN, so replacing `10 ** decimals()` with a hard-coded `1e6` passes them
    /// and the whole suite — the correction would be right by accident. Pairing an 18-dp leg
    /// is what closes the gap: with both legs at 18 dp, value parity IS unit parity, so the
    /// pool must open at exactly `1 << 96` and at tick zero, whichever way the two addresses
    /// sort. A factory that hard-coded the 6-dp correction opens this pool twelve orders out.
    function test_createCurrency_opensThessAMMAtUnitParityWhenTheLegsShareDecimals() public {
        address fiat18 = address(new Fiat18());
        _fundIssuer(fiat18);
        DataTypes.Currency memory c = meta.currency(_createWithFiat("F18", fiat18));

        (uint160 sqrtPriceX96, int24 tick,,) = StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), _ssammId(c));
        assertEq(sqrtPriceX96, SQRT_PRICE_1_TO_1, "no decimal gap: value parity is unit parity");
        assertEq(tick, 0, "and so the pool opens at tick zero, either way up");
    }

    /// @dev The other end of the same read. A leg above 18 dp has no `10 ** (18 - decimals)`
    /// scale factor, and the hook refuses it BY NAME from inside the very `wadScale` call
    /// `_ssammParityPriceX96` makes to price the pool. Derived in the factory instead,
    /// `10 ** (18 - 24)` would panic anonymously before anything named the leg.
    function test_createCurrency_refusesAFiatLegWiderThanWad() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        address fiat24 = address(new Token24());
        ViFiFactory.CurrencyParams memory p = _paramsWithFiat("F24", fiat24, h);
        vm.expectRevert(abi.encodeWithSelector(Errors.ssAMM__UnsupportedDecimals.selector, fiat24, uint8(24)));
        _admit(p);
    }

    /// @dev A^ss is operator-supplied and now enters a curve nothing else bounds. Curve's
    /// stableswap-ng pool enforces `0 < A < 1_000_000` on `ramp_A` (probed on this fork:
    /// 0 refused, 1 accepted, 999_999 accepted, 1_000_000 refused) and this mirrors that
    /// predicate. Curve's FACTORY never enforced it — it accepted A = 0 and A = 2^256/1e18
    /// alike — so this is the first bound the parameter has ever met, and it belongs here
    /// rather than in `ssAMMMath`, which is deliberately asset- and policy-blind.
    /// @dev Both edges are exercised for real, not just refused: an off-by-one bound that
    /// rejected A = 1 or A = 999_999 would be invisible to the refusal tests alone.
    function test_createCurrency_acceptsBothEdgesOfTheAmplificationRange() public {
        bytes32 low = _createWithA("LOW", SSAMM_A_MIN);
        bytes32 high = _createWithA("HIG", SSAMM_A_MAX);
        assertEq(_hookOf(low).amplification(), SSAMM_A_MIN, "A = 1 is admitted");
        assertEq(_hookOf(high).amplification(), SSAMM_A_MAX, "A = 999_999 is admitted");
    }

    /// @dev A = 0 is the sharper of the two refusals: `ssAMMMath.d` computes `Ann - 1` with
    /// `Ann = 4A`, so a zero underflows to an anonymous panic rather than to a named error.
    /// The hook refuses it too (`ssAMM__ZeroAmplification`), but the factory is where the
    /// operator's value enters and the refusal has to name the parameter it refused.
    function test_createCurrency_refusesAZeroAmplification() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        _gateFor("ZER");
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__AmplificationOutOfRange.selector, uint256(0)));
        _createWithA("ZER", 0, h);
    }

    function test_createCurrency_refusesAnAmplificationAtCurvesCeiling() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        _gateFor("BIG");
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__AmplificationOutOfRange.selector, SSAMM_A_CEILING));
        _createWithA("BIG", SSAMM_A_CEILING, h);
    }

    /// @dev The Issuer signs `ssammA` and the factory range-checks it, but the curve runs on the
    /// hook's own amplification. A hook built at any other value is refused, whether or not that value
    /// is in the factory's range, and the error names both. The selector is restated as bytes so the
    /// test pins the error's signature rather than the symbol the fix declares.
    function test_createCurrency_refusesAHookWhoseAmplificationDiffersFromTheSignedOne() public {
        uint256[9] memory hookAs =
            [uint256(1), 7, SSAMM_A - 1, SSAMM_A + 1, SSAMM_A_MAX, SSAMM_A_CEILING, 5_000_000, 1e18, type(uint64).max];
        for (uint256 i = 0; i < hookAs.length; i++) {
            ssAMMHook h = _deployHookFor(hookAs[i]);
            _gateFor("MIS");
            vm.expectRevert(abi.encodeWithSelector(AMPLIFICATION_MISMATCH, SSAMM_A, hookAs[i]));
            _createWithA("MIS", SSAMM_A, h);
        }
    }

    /// @dev Any in-range signed value against any other value a hook can hold, over the whole uint64. Each run mines a
    /// hook and drives a fork admission, about 0.45 s; 24 runs took 10.8 s, so the profile counts (1,000 to
    /// 25,000) are capped.
    /// forge-config: default.fuzz.runs = 24
    /// forge-config: pr.fuzz.runs = 24
    /// forge-config: ci.fuzz.runs = 24
    function test_fuzz_createCurrency_refusesAnyMismatchedAmplification(uint256 signed, uint256 hookA) public {
        signed = bound(signed, SSAMM_A_MIN, SSAMM_A_MAX);
        hookA = bound(hookA, 1, type(uint64).max);
        // signed is at most SSAMM_A_MAX, so the step stays inside uint64
        if (hookA == signed) hookA = signed + 1;
        ssAMMHook h = _deployHookFor(hookA);
        _gateFor("MIS");
        vm.expectRevert(abi.encodeWithSelector(AMPLIFICATION_MISMATCH, signed, hookA));
        _createWithA("MIS", signed, h);
    }

    /// @dev A hook built at the signed value is admitted, and it is the value the curve runs on.
    function test_createCurrency_admitsAHookWhoseAmplificationMatchesTheSignedOne() public {
        bytes32 id = _createWithA("MAT", SSAMM_A);
        assertEq(_hookOf(id).amplification(), SSAMM_A, "the admitted hook runs on the signed value");
    }

    /// @dev An out-of-range signed value still gets the range error: the range check runs first, so
    /// a hook that also differs does not mask it.
    function test_createCurrency_namesTheRangeBeforeTheMismatch() public {
        ssAMMHook h = _deployHookFor(7);
        _gateFor("RNG");
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__AmplificationOutOfRange.selector, SSAMM_A_CEILING));
        _createWithA("RNG", SSAMM_A_CEILING, h);
    }

    /// @dev `f^ss` is registration-fixed at zero and the hook that replaced Curve
    /// prices with no fee term at all. Curve used to charge whatever was registered; the
    /// hook cannot, so a nonzero `ssammFee` would register a currency whose declared fee is
    /// silently never taken. Refused at the door instead.
    function test_createCurrency_refusesANonZerossAMMFee() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        uint256 fee = 1_000_000; // 1 bps in Curve's 1e10 denomination
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__ssAMMFeeUnsupported.selector, fee));
        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "FEE",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: SMALL_PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: fee,
                ssammHook: address(h),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev The mirror of `test_createCurrency_refusesANonZerossAMMFee`, and the reason the
    /// refusal exists: a fee inside the vpAMM pool invalidates canon's Definition 7 root outright.
    /// `ExitMath.optimalR` (`ExitMath.sol:46`) solves the exit quadratic against a FEE-FREE
    /// constant product -- no fee term appears anywhere in its discriminant -- so a
    /// fee-bearing pool makes the exercise leg come up short of what the root predicted.
    /// `FeeParityTest.test_parity_venueFeeBreaksTheExitQuadratic` measured the gap this
    /// produced before this check existed, at the same 30 bps used here:
    /// `Core__ExerciseShortfall(available 666311282503255743027200, required
    /// 666411489669750130889467)`, ~100.21 fiat units short where the fee-free path costs 1
    /// raw unit. Canon says why outright (`core-maths.md:371`, Remark 4): "the swap and the
    /// quadratic are fee-free physics", and places `gamma` instead as a terminal skim on the
    /// USDC leg (`:348`).
    function test_createCurrency_refusesANonZerovpAMMFee() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        uint24 fee = 3000; // 30 bps, the size FeeParityTest measured the shortfall at
        vm.expectRevert(abi.encodeWithSelector(Errors.Factory__vpAMMFeeUnsupported.selector, fee));
        _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "VPF",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: SMALL_PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(h),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: fee,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev The ssAMM leg takes a hook only from the beacon's own list, which says the address runs the
    /// beacon's logic and carries its permission bits. Both wrong addresses are a real proxy with ONE bit moved.
    function test_createCurrency_refusesAHookTheBeaconDidNotDeploy() public {
        address mined = address(_deployHookFor(SSAMM_A));
        _gateFor("BIT");
        _gateFor("BI2");

        address cleared = address(uint160(mined) & ~uint160(Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG));
        vm.expectRevert(abi.encodeWithSelector(HOOK_NOT_PROXY, cleared));
        _createOnHook("BIT", cleared);

        address added = address(uint160(mined) | uint160(Hooks.AFTER_SWAP_FLAG));
        _stashVARQHook();
        vm.expectRevert(abi.encodeWithSelector(HOOK_NOT_PROXY, added));
        _createOnHook("BI2", added);
    }

    /// @dev A proxy of the beacon that someone else built looks exactly like one of its own: the same code, the
    /// same logic, initialized with the same parameters, at an address with the right bits. Only the list tells
    /// them apart, and its creator could have seeded its storage with anything.
    function test_createCurrency_refusesALookAlikeProxyOfTheBeacon() public {
        address beacon = factory.ssammBeacon();
        address lookAlike = address(uint160(uint256(keccak256("look-alike proxy")) << 14) | _ssammHookFlags());
        bytes memory initialization = abi.encodeCall(IHookLogic.initialize, (abi.encode(SSAMM_A, uint256(SSAMM_TAU))));
        deployCodeTo(
            "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol:BeaconProxy",
            abi.encode(beacon, initialization),
            lookAlike
        );
        assertEq(ssAMMHook(lookAlike).amplification(), SSAMM_A, "it reports the signed value");
        assertEq(ssAMMHook(lookAlike).commitmentLock(), SSAMM_TAU, "and an honest lock");
        assertFalse(IHookBeacon(beacon).isProxy(lookAlike), "but the beacon did not deploy it");

        _gateFor("ALK");
        _stashVARQHook();
        vm.expectRevert(abi.encodeWithSelector(HOOK_NOT_PROXY, lookAlike));
        _createOnHook("ALK", lookAlike);
    }

    /// @dev Zero is the same refusal and the one that most needs naming: `address(0)` in a
    /// `PoolKey` is not an error to v4 but a valid, hookless VANILLA pool, so without this the
    /// factory would open, price and register an ssAMM with no curve behind it and no `shares`
    /// row to hold `S_G`.
    function test_createCurrency_refusesAZeroHook() public {
        _gateFor("NIL");
        _stashVARQHook();
        vm.expectRevert(abi.encodeWithSelector(HOOK_NOT_PROXY, address(0)));
        _createOnHook("NIL", address(0));
    }

    /// @dev A hook serves ONE pool. `BaseCustomAccounting` binds its `PoolKey` one-shot and
    /// reverts `VARQ__AlreadyInitialized` on any second key (`BaseCustomAccounting.sol:320`), so a
    /// hook that is already someone else's cannot be re-used here -- and the refusal has to
    /// reach the caller rather than being swallowed. v4 re-throws a reverting hook inside
    /// `WrappedError`, so the inner selector is named: an unrelated failure inside the
    /// PoolManager would satisfy a bare expectation just as well.
    /// @dev The hook is taken the only way it can be: the factory opened an earlier currency on it.
    function test_createCurrency_refusesAHookAlreadyBoundToAnotherPool() public {
        ssAMMHook taken = _deployHookFor(SSAMM_A);
        _gateFor("TKN");
        _createOnHook("TKN", address(taken));
        _gateFor("TK2");
        // The builder below names a VARQ hook after the expectation, so it is deployed now.
        _stashVARQHook();

        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(taken),
                IHooks.beforeInitialize.selector,
                abi.encodeWithSelector(BaseCustomAccounting.AlreadyInitialized.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        _createOnHook("TK2", address(taken));
    }

    /// @dev A stranger cannot open a pool on a mined hook, so they cannot block the currency that
    /// hook was mined for: their initialize reverts, and the factory then opens the pool on it.
    function test_createCurrency_opensOnAHookAStrangerTriedToInitialize() public {
        ssAMMHook mined = _deployHookFor(SSAMM_A);
        // cNGN < USDC by address, so this is a properly sorted key, and both legs are 6 dp.
        PoolKey memory rival = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: SSAMM_POOL_FEE,
            tickSpacing: SSAMM_TICK_SPACING,
            hooks: IHooks(address(mined))
        });
        address stranger = makeAddr("stranger");

        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(mined),
                IHooks.beforeInitialize.selector,
                abi.encodeWithSelector(Errors.ssAMM__NotFactory.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        vm.prank(stranger);
        IPoolManager(Addresses.POOL_MANAGER).initialize(rival, SQRT_PRICE_1_TO_1);
        assertEq(address(mined.poolKey().hooks), address(0), "the stranger bound nothing");

        _gateFor("TKN");
        bytes32 id = _createOnHook("TKN", address(mined));
        assertEq(address(meta.currency(id).ssammKey.hooks), address(mined), "the currency opened on the mined hook");
    }

    /// @dev The registry's own bookkeeping: the id is enumerable (what `navL()` walks) and the
    /// three registration parameters read back, since `seedAmounts` re-derives `W_F` from
    /// them rather than from stored ledger state.
    function test_createCurrency_recordsTheRegistrationParameters() public {
        bytes32 id = _createNgn();
        assertEq(meta.currencyIds(0), id, "the id is enumerable");
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.provision, PROVISION, "Delta^gen_U recorded");
        assertEq(c.premium, PREMIUM, "I_R recorded");
        assertEq(c.buffer, BUFFER, "zeta recorded");
        assertEq(address(c.rateSource), rateSource, "the currency's own rate source");
    }

    /// @dev ONE INPUT PRODUCES BOTH LEGS' METADATA AND THE REGISTRY ID, so this asserts the
    /// whole derivation in one place: `currencyName = "NGN"` deploys `FT-NGN`/`NGNV` against
    /// `RT-NGN`/`rNGNV` and keys the registry at `keccak256("NGN")`.
    /// @dev IT IS THE ONLY TEST THAT READS THE ERC-20 METADATA AT ALL, and it is worth a test
    /// because the pair is the only part of a currency a holder or a block explorer ever sees
    /// by name. A leg named after the other one, an `r` prefix or a `V` suffix dropped from
    /// one side, or an id that stopped tracking the currencyName would leave every other assertion in
    /// this suite green -- they all address a currency by the `bytes32` the factory hands back.
    function test_createCurrency_namesBothLegsFromTheCode() public {
        bytes32 id = _createNgn();
        assertEq(id, keccak256("NGN"), "the id is the currencyName, hashed");
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.ft.name(), "FT-NGN", "FT name");
        assertEq(c.ft.symbol(), "NGNV", "FT symbol");
        assertEq(c.rt.name(), "RT-NGN", "RT name");
        assertEq(c.rt.symbol(), "rNGNV", "RT symbol");
    }

    /// @dev Proposition 7(iii) / Remark 6: "a premium so large that the parallel market
    /// values the currency at less than half its official rate is a currency genesis rightly
    /// refuses." At zeta = 0 the ceiling is 2*O_R/1.1 = 2423 NGN/USD; I_R = 20*O_R puts FMR
    /// at 21*O_R = 27993, far past it.
    /// @dev `expectPartialRevert`, not a bare `expectRevert`: `GenesisMath__Infeasible` carries two
    /// arguments, and a bare expectRevert here would also be satisfied by any unrelated
    /// arithmetic revert reached before the guard.
    /// @dev The rate is read BEFORE the expectation is armed. Inline, the `rate()` call is
    /// an external call evaluated while building the argument, and the cheatcode latches
    /// onto that one instead — this test failed with "next call did not revert as expected"
    /// until it was hoisted.
    function test_createCurrency_refusesAnInfeasiblePremium() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        uint256 infeasiblePremium = 20 * IRateSource(rateSource).rate(keccak256("NGN"));
        vm.expectPartialRevert(Errors.GenesisMath__Infeasible.selector);
        _create(PROVISION, infeasiblePremium, 0, h);
    }

    /// @dev Errata E-10, the other canon refusal: a zero premium seeds `Y_F = 0` and the
    /// pool cannot quote.
    function test_createCurrency_refusesAZeroPremium() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        vm.expectRevert(Errors.GenesisMath__ZeroPremium.selector);
        _create(PROVISION, 0, BUFFER, h);
    }

    /// @dev Construction is a configuration act, not a public one — it draws real
    /// USDC out of the float and seeds the ssAMM with `W_F` for genesis shares owned by an
    /// Issuer of the caller's choosing (D116).
    function test_createCurrency_revertsForAnUnappointedCaller() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        vm.prank(issuer);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, issuer, VifiKeeper.createCurrency.selector)
        );
        _create(PROVISION, PREMIUM, BUFFER, h);
    }

    /// @dev A second registration at the same id would orphan the first currency's two pools
    /// and push the id into `currencyIds` twice, which `navL()` would then double-count.
    /// The float is deliberately still large enough to fund the second draw, so this reaches
    /// the existence check rather than tripping Core__DrawExceedsMax on the way.
    function test_createCurrency_refusesADuplicateId() public {
        bytes32 id = _createNgn();
        ssAMMHook second = _deployHookFor(SSAMM_A);
        assertGe(meta.maxDraw(), PROVISION, "the second construction would otherwise be affordable");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyExists.selector, id));
        _create(PROVISION, PREMIUM, BUFFER, second);
    }

    /// @dev The provision is drawn from the float, so a currency larger than the float is
    /// refused by the same `maxDraw()` bound `drawFloat` carries — the core cannot deploy
    /// value it does not hold.
    /// @dev THE REFUSAL NAMES THE FLOAT'S WHOLE LEG, `U_vifi`, not the `(1-zeta)` share or the whole
    /// provision. Before the airlock split a 400k provision against a 300k float asked the float for
    /// 200k and was let through; the buffer that made up the difference simply stayed in `A_U`,
    /// where `maxDraw()` went on offering it.
    /// @dev AND THE CEILING IS `deployableFloat()`, NOT THE FLOAT. Canon's OQ-4 buffer floor
    /// holds back `navL() / 100`, so the number this refusal names is strictly below the float
    /// the fixture seeded. It is read off the contract rather than restated, because the
    /// ceiling is the thing under test.
    function test_createCurrency_refusesAProvisionLargerThanTheFloat() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        uint256 ceiling = meta.deployableFloat();
        assertLt(ceiling, GENESIS_FLOAT, "the floor is what makes this ceiling lower than the float");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DrawExceedsMax.selector, 360_000e6, ceiling));
        _create(400_000e6, PREMIUM, BUFFER, h);
    }

    /// @dev The registration publishes the id, both tokens, the theta floor and the float the genesis drew. The draw
    /// is rebuilt from the genesis maths and not read off the core, so an event that agreed with a wrong ledger would
    /// not pass
    function test_registerCurrency_emitsTheRegistration() public {
        vm.recordLogs();
        bytes32 id = _createNgn();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        DataTypes.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, c.genesisOr, PREMIUM, BUFFER);
        uint256 drawn = g.xR / 1e12 + g.cU / 1e12 - GenesisMath.issuerUsdc(PROVISION);

        uint256 found;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(meta) || logs[i].topics[0] != IRegistry.CurrencyRegistered.selector) {
                continue;
            }
            found++;
            assertEq(logs[i].topics[1], id, "the id");
            assertEq(address(uint160(uint256(logs[i].topics[2]))), address(c.ft), "the fiat token");
            assertEq(address(uint160(uint256(logs[i].topics[3]))), address(c.rt), "the redemption token");
            (uint256 thetaMin, uint256 emittedDrawn) = abi.decode(logs[i].data, (uint256, uint256));
            assertEq(thetaMin, THETA_MIN, "the theta floor");
            assertEq(emittedDrawn, drawn, "the float the genesis drew");
        }
        assertEq(found, 1, "one registration, one event");
        assertGt(drawn, 0, "not vacuous: the genesis drew float");
    }

    /// @dev THE ONLY-FACTORY GATE: only the
    /// bound factory may write the registry, because registerCurrency moves the float and
    /// mints both legs.
    function test_registerCurrency_revertsForAnyoneButTheFactory() public {
        DataTypes.Currency memory c;
        GenesisMath.Genesis memory g;
        vm.prank(issuer);
        vm.expectRevert(Errors.Core__NotFactory.selector);
        meta.registerCurrency(keccak256("NGN"), c, g, THETA_MIN);
    }

    /// @dev `registerCurrency` is handed `ft`, `rt`, `vpammKey` and `ftIsCurrency0` as four
    /// separate facts and then moves money against all four. `onlyFactory` makes a key that
    /// names some other pair a factory bug rather than an attacker's move, but the core is
    /// the side holding the money: it must not fund a pool whose legs are not the two tokens
    /// it just minted.
    ///
    /// The decoy pool is really initialised first, and deliberately names cNGN/USDC — a pair
    /// `MetaVifi` genuinely holds a balance of. Without the check the callback reads THAT
    /// pool's slot0, mints against it, and `_settle` pays out of the core's own holdings; an
    /// uninitialised decoy would be stopped by v4's own `PoolNotInitialized` and would prove
    /// nothing about this guard.
    function test_registerCurrency_refusesAKeyThatNamesOtherTokens() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, _oR(meta, id), PREMIUM, BUFFER);

        // cNGN < USDC by address, so this is a properly sorted, live v4 key in every respect
        // except that neither leg is this currency's.
        PoolKey memory decoy = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: VPAMM_FEE,
            tickSpacing: VPAMM_TICK_SPACING,
            hooks: IHooks(address(0))
        });
        IPoolManager(Addresses.POOL_MANAGER).initialize(decoy, SQRT_PRICE_1_TO_1);
        c.vpammKey = decoy;

        bytes32 other = keccak256("GHS");
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__KeyMismatch.selector, other));
        meta.registerCurrency(other, c, g, THETA_MIN);
    }

    /// @dev The orientation flag on its own, with the key left correct. `ftIsCurrency0` is
    /// what `unlockCallback` branches on to decide which leg amount is `amount0`, so an
    /// inverted flag offers the FT amount as the RT leg and mints a position of the wrong
    /// size against a correctly-named pool. Measured before the guard existed: this call
    /// SUCCEEDED — a silent corruption with no address to point at, which is why the flag is
    /// checked against the addresses rather than trusted.
    function test_registerCurrency_refusesAnInvertedCurrencyOrdering() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, _oR(meta, id), PREMIUM, BUFFER);

        c.ftIsCurrency0 = !c.ftIsCurrency0;

        bytes32 other = keccak256("GHS");
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__KeyMismatch.selector, other));
        meta.registerCurrency(other, c, g, THETA_MIN);
    }

    /// @dev The ssAMM key's turn, and the defect that storing a bare `PoolId` created: a
    /// hash cannot be recomputed from the parts the core holds, so the id the factory handed
    /// over was recorded and never checked — the same trusted-but-unverified value the
    /// vpAMM's `Core__KeyMismatch` already closes, on the other book. The whole key can be
    /// checked, and must be: `S_G` and the G-book's reserves are keyed on this pool, so a
    /// key naming another pair books the Issuer's genesis claim on a different market.
    /// @dev The decoy names cNGN/USDC — properly sorted, and a pair the core really holds a
    /// balance of — and it is deliberately NOT initialised on the PoolManager, because
    /// `registerCurrency` never touches the ssAMM pool: nothing downstream of this check
    /// would have refused it.
    function test_registerCurrency_refusesAnssAMMKeyThatNamesOtherTokens() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, _oR(meta, id), PREMIUM, BUFFER);

        c.ssammKey = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: SSAMM_POOL_FEE,
            tickSpacing: SSAMM_TICK_SPACING,
            hooks: IHooks(address(_hookOf(id)))
        });

        bytes32 other = keccak256("GHS");
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__KeyMismatch.selector, other));
        meta.registerCurrency(other, c, g, THETA_MIN);
    }

    /// @dev The hook field on its own, with the pair left correct. `address(0)` in a
    /// `PoolKey` is not an error to v4 — it is a valid, hookless vanilla pool — so an ssAMM
    /// key that lost its hook names a REAL pool, one no curve prices and no `shares` row
    /// tracks. The core reads no hook off the factory any more -- there is none to read -- so
    /// a zero here is refused by name rather than reaching a call to an address with no code.
    function test_registerCurrency_refusesAnssAMMKeyWithoutTheHook() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, _oR(meta, id), PREMIUM, BUFFER);

        c.ssammKey.hooks = IHooks(address(0));

        bytes32 other = keccak256("GHS");
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__KeyMismatch.selector, other));
        meta.registerCurrency(other, c, g, THETA_MIN);
    }

    /// @dev The two fields the pair-and-hooks clauses leave free. `fee` and `tickSpacing`
    /// are the factory's constants and the core does not hold a copy to compare against, so
    /// checking them by equality would only assert agreement with a second copy invented
    /// here. The hook answers instead: a `PoolId` is the hash of every field, and the hook
    /// hands back the one key it BOUND itself to. One read closes both fields, and would close
    /// any field a future key gained.
    function test_registerCurrency_refusesAnssAMMKeyWithTheWrongPoolConstants() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, _oR(meta, id), PREMIUM, BUFFER);
        bytes32 other = keccak256("GHS");

        c.ssammKey.tickSpacing = SSAMM_TICK_SPACING + 1;
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__KeyMismatch.selector, other));
        meta.registerCurrency(other, c, g, THETA_MIN);

        c.ssammKey.tickSpacing = SSAMM_TICK_SPACING;
        c.ssammKey.fee = SSAMM_POOL_FEE + 1;
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__KeyMismatch.selector, other));
        meta.registerCurrency(other, c, g, THETA_MIN);
    }

    /// @dev `GenesisMath__ZeroPremium` refuses `I_R == 0`, but `Y_F = I_R * X_R / 1e18` floors, so a
    /// premium of 1 wei against a dust provision seeds `Y_F = 0` through a different door —
    /// canon's Errata E-10 condition reached without a zero premium. `GenesisMath__ZeroPoolLeg`
    /// closes that door, refusing at `construct` before
    /// `createCurrency` deploys anything.
    ///
    /// Before that guard existed this input passed both refusals, deployed FT, RT, the ssAMM
    /// pool and the vpAMM pool, and only failed deep inside v4's unlock callback on
    /// `Position.CannotUpdateEmptyPosition` — see the task-5 report for the earlier trace.
    function test_createCurrency_refusesAGenesisThatWouldMintNoLiquidity() public {
        ssAMMHook h = _deployHookFor(SSAMM_A);
        vm.expectRevert(Errors.GenesisMath__ZeroPoolLeg.selector);
        _create(1, 1, BUFFER, h);
    }

    /// @dev CM section 5.7: "the Issuer's 10% leg seeds the SSAMM — their genesis W_F paired
    /// 1:1 with their rwaFiat". `S_G > 0` from birth is what closes the first-depositor
    /// inflation surface, and it is the hook's `shares` ROW rather than an LP balance: the
    /// hook custodies both reserves, so there is no token for the Issuer to hold.
    /// @dev THE SEED IS PART OF `createCurrency` (D116). The core keeps `W_F` and the keeper pulls
    /// the Issuer's rwaFiat onto the core inside the registering lock, so neither the factory nor
    /// the keeper ever holds a leg, and the Issuer ends up holding shares rather than loose fiat.
    /// @dev The reserves are read back through the KEY's ordering, not as `(ft, fiat)`. FT
    /// is CREATEd at a nonce-dependent address, so `amount0` is whichever leg sorts lower,
    /// and an implementation that passed `(wF, rwaAmount)` positionally would put `W_F` in
    /// the fiat slot. Measured: at this fixture's ordering the hook refuses that deposit
    /// first, `ssAMMMath__DidNotConverge()` out of the D solve, because the transposed pair is skewed
    /// by the whole 1e12 decimal gap once scaled. The FT-side equality below is the
    /// statement of intent — it names the leg rather than leaving the curve to notice.
    function test_createCurrency_givesTheIssuerGenesisGuarantorShares() public {
        uint256 fiatBefore = IERC20(Addresses.CNGN).balanceOf(issuer);
        bytes32 id = _createNgn();
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 wF, uint256 rwaAmount) = factory.seedAmounts(id);

        ssAMMHook hook = _hookOf(id);
        uint256 sG = hook.shares(issuer);
        assertGt(sG, 0, "S_G > 0 from birth");
        // Sharper than `sG > 0` alone: nothing else has deposited into this pool, so no
        // spendable holder other than the Issuer can hold any of the genesis claim, so an
        // implementation that credited the core or the keeper, or split the claim, fails here.
        // The one gap is the `SSAMM_MINIMUM_LIQUIDITY` lock on `address(0)`, which is not a third
        // party (nothing can ever call as the zero address), so it is subtracted out.
        assertEq(sG, hook.totalShares() - SSAMM_MINIMUM_LIQUIDITY, "the Issuer holds the whole spendable G-book");

        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 ftReserve, uint256 fiatReserve) =
            V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft) ? (r0, r1) : (r1, r0);
        assertEq(ftReserve, wF, "the whole W_F went into the FT leg, in the key's own order");
        assertEq(fiatReserve, rwaAmount, "paired with the Issuer's rwaFiat");
        // Value parity of the reserves the hook custodies; 1e12 is the 18-to-6 decimal gap,
        // and this is what catches a dropped scaling.
        assertApproxEqAbs(fiatReserve * 1e12, ftReserve, 1e12, "the book opens at value parity");
        assertEq(fiatBefore - IERC20(Addresses.CNGN).balanceOf(issuer), rwaAmount, "the Issuer paid the fiat leg");
        assertEq(c.ft.balanceOf(issuer), 0, "and holds no loose W_F");
        // Nothing is left behind on the factory or the keeper, neither of which has a way to
        // return a token stranded on it.
        assertEq(c.ft.balanceOf(address(factory)), 0, "the factory keeps no FT");
        assertEq(IERC20(Addresses.CNGN).balanceOf(address(factory)), 0, "the factory keeps no fiat");
        assertEq(c.ft.balanceOf(address(keeper)), 0, "the keeper keeps no FT");
        assertEq(IERC20(Addresses.CNGN).balanceOf(address(keeper)), 0, "the keeper keeps no fiat");
    }

    /// @dev One number, one derivation. The scale `10 ** (18 - decimals)` is the hook's, and
    /// both of the things the factory needs it for go THROUGH the hook: the opening price via
    /// `wadScale(currency)` before the pool exists, the Issuer's genesis seed via the frozen
    /// `wadScales()` after it does. `TwoFacedFiat` is what separates that from the factory
    /// re-deriving either one itself — it answers 6 dp to the hook and 8 to every other
    /// caller, so each assertion below fails on a factory-side live read and passes on the
    /// hook's.
    /// @dev The Issuer is funded for the WRONG sizing as well as the right one, so the seed
    /// assertion fails on the number rather than on a balance. A test that starved the wrong
    /// path would pass against any refusal at all, including an unrelated one.
    /// @dev Both halves matter for different reasons. The seed is recoverable-looking and is
    /// not: the pool would simply hold a book skewed by the whole decimal gap. The PRICE is
    /// worse — nothing reads `slot0` again until a swap, so a pool opened on the wrong scale
    /// is wrong in the one place no later assertion looks.
    function test_createCurrency_pricesAndSeedsOnTheScaleTheHookFroze() public {
        // The hook is mined FIRST: the leg has to be told which address gets the honest
        // answer, and one hook serves one pool, so it cannot be a fixture-wide address.
        ssAMMHook hook = _deployHookFor(SSAMM_A);
        TwoFacedFiat fiat = new TwoFacedFiat(address(hook));
        // Far past both sizings: an 8-dp read would ask for 100x the 6-dp leg.
        fiat.mint(issuer, 1e30);
        _approvePermit2(issuer, address(fiat));
        bytes32 id = _createWithFiat("FROZE", address(fiat), hook);
        DataTypes.Currency memory c = meta.currency(id);
        PoolId ssammId = _ssammId(c);
        bool ftFirst = address(c.ft) < address(fiat);

        (uint256 scale0, uint256 scale1) = hook.wadScales();
        assertEq(ftFirst ? scale1 : scale0, 1e12, "the hook froze the fiat leg at the 6 dp it was shown");
        assertEq(ftFirst ? scale0 : scale1, 1, "and FT at 18");

        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), ssammId);
        assertEq(
            sqrtPriceX96,
            ftFirst ? SSAMM_PARITY_FT_FIRST : SSAMM_PARITY_FIAT_FIRST,
            "the pool opens on the frozen scale, not on what decimals() told the factory"
        );

        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 ftReserve, uint256 fiatReserve) = ftFirst ? (r0, r1) : (r1, r0);
        uint256 wF = GenesisMath.construct(SMALL_PROVISION * 1e12, c.genesisOr, PREMIUM, BUFFER).wF;
        assertEq(ftReserve, wF, "the whole W_F went into the FT leg");
        assertEq(
            fiatReserve, Math.ceilDiv(wF, 1e12), "and the counter leg is sized on the frozen scale too, rounded up"
        );
    }

    /// @dev The rate FALLS after registration. `createCurrency` minted and seeded `W_F` at the
    /// genesis `O_R`, and `seedAmounts` must keep answering that number: it reconstructs the
    /// construction from the recorded genesis rate, never the live one, so a reader sizing
    /// against it later is told what was actually seeded.
    /// @dev `O_R = 1000` and `I_R = 50` rather than the fixture's numbers because
    /// Proposition 7(iii) bounds `I_R` against `O_R`, and this test needs a rate it can move
    /// in both directions while both endpoints stay feasible.
    function test_seedAmounts_readsTheGenesisRateAfterTheRateFalls() public {
        address gate = _gateFor("DOWN");
        _mockOracleRate(gate, keccak256("DOWN"), 1_000e18);
        bytes32 id = _createWithRate("DOWN", gate, 50e18);
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 r0, uint256 r1) = _hookOf(id).reserves();
        (uint256 ftReserve,) = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft) ? (r0, r1) : (r1, r0);

        _mockOracleRate(gate, id, 500e18);

        (uint256 wF,) = factory.seedAmounts(id);
        assertEq(wF, ftReserve, "the genesis W_F, not one re-derived at the live rate");
        assertEq(c.ft.balanceOf(issuer), 0, "and no genesis FT is stranded on the Issuer");
    }

    /// @dev The other direction: a risen rate would re-derive a `W_F` larger than was ever minted.
    function test_seedAmounts_readsTheGenesisRateAfterTheRateRises() public {
        address gate = _gateFor("UP");
        _mockOracleRate(gate, keccak256("UP"), 1_000e18);
        bytes32 id = _createWithRate("UP", gate, 50e18);
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 r0, uint256 r1) = _hookOf(id).reserves();
        (uint256 ftReserve,) = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft) ? (r0, r1) : (r1, r0);

        _mockOracleRate(gate, id, 2_000e18);

        (uint256 wF,) = factory.seedAmounts(id);
        assertEq(wF, ftReserve, "the seed is the genesis W_F, whatever the rate has since done");
    }

    /// @dev M13: the fiat leg scales to ITS OWN decimals, not to a hard-coded `1e12`. Every
    /// other seed test pairs 6-dp cNGN, which is exactly what makes `W_F / 1e12`
    /// indistinguishable from the general form — with an 18-dp counter leg the gap closes and
    /// value parity IS unit parity, so the correct fiat leg is `W_F` itself.
    function test_createCurrency_scalesTheSeedsFiatLegToTheCounterLegsDecimals() public {
        address fiat18 = address(new Fiat18());
        _fundIssuer(fiat18);
        bytes32 id = _createWithFiat("F18", fiat18);
        DataTypes.Currency memory c = meta.currency(id);

        (uint256 r0, uint256 r1) = _hookOf(id).reserves();
        (uint256 ftReserve, uint256 fiatReserve) =
            V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft) ? (r0, r1) : (r1, r0);
        uint256 wF = GenesisMath.construct(SMALL_PROVISION * 1e12, c.genesisOr, PREMIUM, BUFFER).wF;
        assertEq(ftReserve, wF, "the whole W_F");
        assertEq(fiatReserve, wF, "an 18-dp counter leg pairs by UNITS: the fiat leg is W_F, not W_F/1e12");
        assertEq(IERC20(fiat18).balanceOf(issuer), 1e30 - wF, "and the Issuer paid exactly that");
        // The SSAMM_MINIMUM_LIQUIDITY lock sits on address(0), not on any spendable holder, so it
        // is subtracted out here the same way as in the sibling genesis test above.
        ssAMMHook hook = _hookOf(id);
        assertEq(
            hook.shares(issuer),
            hook.totalShares() - SSAMM_MINIMUM_LIQUIDITY,
            "and the Issuer holds the whole spendable G-book"
        );
        assertGt(hook.shares(issuer), 0, "S_G > 0 from birth in this ordering too");
    }
}
