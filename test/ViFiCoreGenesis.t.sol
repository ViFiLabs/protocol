// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Test} from "@forge-std/Test.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {MockOracleGate} from "src/mocks/MockOracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {Dollars} from "src/utils/Money.sol";
import {AirlockHarness} from "test/utils/AirlockHarness.sol";
import {MalformedOracleGate, RevertingOracleGate} from "test/utils/OracleGateMocks.sol";
import {MockToken} from "test/utils/TokenMocks.sol";

error DecimalsUnavailable();

contract RevertingDecimalsToken {
    function decimals() external pure returns (uint8) {
        revert DecimalsUnavailable();
    }
}

/// @notice Gate that reaches back into Core for the currency being registered.
/// @dev The direct door holds the lock open across the gate call, so the gate
/// reaches every `onlyWhenUnlocked` verb. Registration polls before it writes,
/// so `_requireVFiat` still finds no proxy. The revert is swallowed and its
/// selector recorded, because a bubbled revert would fail the outer call and
/// prove nothing about which guard fired.
contract CurrencyProbingOracleGate is IOracleGate {
    IViFiCore internal immutable i_core;
    bytes32 internal immutable i_ccy;
    uint256 internal immutable i_rate;
    bytes4 public observedRevertSelector;
    bool public probed;

    constructor(IViFiCore core_, bytes32 ccy_, uint256 rate_) {
        i_core = core_;
        i_ccy = ccy_;
        i_rate = rate_;
    }

    function poke() external returns (bool accepted, uint256 newRate, RejectReason reason) {
        probed = true;
        try i_core.expansion(i_ccy, 1e6) returns (BalanceDelta) {
            observedRevertSelector = bytes4(0);
        } catch (bytes memory err) {
            observedRevertSelector = bytes4(err);
        }
        return (true, i_rate, RejectReason.NONE);
    }
}

contract GenesisHarness is AirlockHarness {
    constructor(address _governance, address _usdc) AirlockHarness(_governance, _usdc) {}

    function registrationConfigOf(bytes32 ccy) external view returns (DataTypes.RegistrationConfig memory) {
        return _coreStorage().vfes[ccy].config;
    }

    function currencyParamsOf(bytes32 ccy) external view returns (DataTypes.CurrencyParams memory) {
        return _coreStorage().vfes[ccy].params;
    }

    function bookConfigOf(bytes32 ccy, bytes32 wrapper) external view returns (DataTypes.BookConfig memory) {
        return _coreStorage().vfes[ccy].books[wrapper].cfg;
    }

    function bookScaleOf(bytes32 ccy, bytes32 wrapper) external view returns (uint256) {
        return _coreStorage().vfes[ccy].books[wrapper].rwaScale;
    }

    function openingState(bytes32 ccy)
        external
        view
        returns (uint256 oR, uint64 acceptedAt, uint256 sL, DataTypes.Status status)
    {
        DataTypes.VFE storage vfe = _coreStorage().vfes[ccy];
        return (vfe.oR, vfe.oRTimestamp, vfe.sL, vfe.status);
    }

    function currencyCount() external view returns (uint256) {
        return _coreStorage().currencyIds.length;
    }

    function currencyAt(uint256 index) external view returns (bytes32) {
        return _coreStorage().currencyIds[index];
    }
}

contract ViFiCoreGenesisTest is Test {
    struct GenesisRowExpected {
        uint256 sU;
        uint256 sR;
        uint256 sF;
        uint256 xR;
        uint256 yF;
        uint256 zF;
        uint256 hU;
        uint256 eU;
    }

    bytes32 internal constant CCY = keccak256("TTD.v1");
    address internal constant GOVERNANCE = address(0xA11CE);
    address internal constant CURATOR = address(0xC0A7);
    address internal constant ISSUER = address(0xB0B);
    address internal constant USER = address(0xCAFE);
    uint256 internal constant WAD = 1e18;
    uint256 internal constant INITIAL_FLOAT = 200e18;
    uint256 internal constant PROVISION = 100e18;
    uint256 internal constant OPENING_RATE = 18e18;
    uint256 internal constant ISSUER_RATE = 10e18;

    GenesisHarness internal core;
    MockToken internal wrapperToken;
    MockToken internal fiatProxy;
    MockToken internal usdc;
    MockOracleGate internal gate;

    function setUp() public {
        // A live token rather than a bare address: the wrapper guards compare
        // against the settlement asset, and a codeless one never reaches them.
        usdc = new MockToken("USD Coin", "USDC", 6);
        core = new GenesisHarness(GOVERNANCE, address(usdc));
        wrapperToken = new MockToken("RWA", "RWA", 6);
        fiatProxy = new MockToken("vFiat", "VF", 18);
        gate = new MockOracleGate();
        gate.setNextRate(OPENING_RATE);

        // Issue #36 consumes existing Vault float. The treasury intake that
        // creates it is outside registration, so the harness supplies that
        // precondition and the call below uses the production genesis path.
        core.seedFloat(INITIAL_FLOAT);
    }

    function test_registerCurrency_initializesAtomicZeroHeadroomGenesis() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.gamma = 0;
        p.alphaShare = 0;
        p.fSS = 0;

        vm.expectEmit(address(core));
        emit IViFiCore.PoolCreated(CCY, bytes32(0), false);
        vm.expectEmit(address(core));
        emit IViFiCore.PoolCreated(CCY, p.wrapper, true);
        vm.expectEmit(address(core));
        emit IViFiCore.CurrencyRegistered(CCY, address(fiatProxy));

        vm.prank(GOVERNANCE);
        (bytes32 currencyId, address proxy) = core.registerCurrency(p);

        assertEq(currencyId, CCY);
        assertEq(proxy, address(fiatProxy));
        _assertConfiguration(p, 1e12);
        _assertRow(
            GenesisRowExpected({
                sU: PROVISION,
                sR: PROVISION,
                sF: 1_800e18,
                xR: PROVISION,
                yF: 1_000e18,
                zF: 800e18,
                hU: 0,
                eU: PROVISION
            })
        );

        (uint256 rate, uint64 acceptedAt, uint256 sL, DataTypes.Status status) = core.openingState(CCY);
        assertEq(rate, OPENING_RATE);
        assertEq(acceptedAt, uint64(block.timestamp));
        assertEq(sL, PROVISION - 2, "independent NAV-leg floors");
        assertEq(uint256(status), uint256(DataTypes.Status.Active));
        assertEq(core.floatOf(), INITIAL_FLOAT - PROVISION);
        assertEq(core.currencyCount(), 1);
        assertEq(core.currencyAt(0), CCY);
        assertEq(Dollars.unwrap(core.nav()), INITIAL_FLOAT - 2, "booked NAV carries the same floor residue");
        core.checkVfe(CCY);
    }

    function test_registerCurrency_routesZetaToHeadroomBeforeVpammSeed() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.zeta = 0.05e18;
        p.aSS = 1;
        p.params.rrMax = WAD;

        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        _assertRow(
            GenesisRowExpected({
                sU: PROVISION, sR: 95e18, sF: 1_710e18, xR: 95e18, yF: 950e18, zF: 760e18, hU: 0, eU: PROVISION
            })
        );
        (,, uint256 sL,) = core.openingState(CCY);
        assertEq(sL, PROVISION - 1, "independent NAV-leg floors");
        core.checkVfe(CCY);
    }

    function test_registerCurrency_acceptsInclusiveAdmissionCeilings() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.zeta = WAD - 1;
        p.gamma = 500;
        p.alphaShare = 10_000;
        p.aSS = 1_000_000;
        p.fSS = 100;
        p.tau = 1 days;
        p.params.rrMax = 1_000e18;

        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        _assertConfiguration(p, 1e12);
        core.checkVfe(CCY);
    }

    function test_registerCurrency_acceptsWiredCurator() public {
        core.seedRoles(address(0), CURATOR);

        vm.prank(CURATOR);
        core.registerCurrency(_params(wrapperToken));

        assertEq(core.registrationConfigOf(CCY).fiatProxy, address(fiatProxy));
    }

    function test_registerCurrency_gas() public {
        vm.prank(GOVERNANCE);
        core.registerCurrency(_params(wrapperToken));
        vm.snapshotGasLastCall("ViFiCore.registerCurrency genesis");
    }

    function test_registerCurrency_revertsForNonCurator() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, USER, address(0)));
        vm.prank(USER);
        core.registerCurrency(_params(wrapperToken));
    }

    function test_registerCurrency_rejectsDuplicateRegistration() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        vm.expectRevert(abi.encodeWithSelector(Errors.LIFECYCLE__AlreadyRegistered.selector, CCY));
        vm.prank(GOVERNANCE);
        core.registerCurrency(p);
    }

    function test_registerCurrency_rejectedOpeningRateRollsBackAllState() public {
        gate.setVerdict(false, IOracleGate.RejectReason.NO_PRINT);

        vm.expectRevert(Errors.LIFECYCLE__NoOpeningRate.selector);
        vm.prank(GOVERNANCE);
        core.registerCurrency(_params(wrapperToken));

        _assertRegistrationRolledBack();
    }

    function test_registerCurrency_zeroOpeningRateRollsBackAllState() public {
        gate.setNextRate(0);

        vm.expectRevert(Errors.LIFECYCLE__NoOpeningRate.selector);
        vm.prank(GOVERNANCE);
        core.registerCurrency(_params(wrapperToken));

        _assertRegistrationRolledBack();
    }

    function test_registerCurrency_revertingGateRollsBackAllState() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.oracleGate = address(new RevertingOracleGate());

        vm.expectRevert(Errors.LIFECYCLE__NoOpeningRate.selector);
        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        _assertRegistrationRolledBack();
    }

    function test_registerCurrency_malformedGateReplyRollsBackAllState() public {
        MalformedOracleGate malformed = new MalformedOracleGate();
        malformed.setReply(MalformedOracleGate.Reply.SHORT);
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.oracleGate = address(malformed);

        vm.expectRevert(Errors.LIFECYCLE__NoOpeningRate.selector);
        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        _assertRegistrationRolledBack();
    }

    /// @dev The gate call runs inside the open session and can reach every
    /// `onlyWhenUnlocked` verb. Registration polls before it writes, so the
    /// probe finds no proxy. Without that ordering an expansion could land on a
    /// currency whose pool is not yet seeded, and `_seedPool` would then assign
    /// `xR` and `yF` over live reserves.
    function test_registerCurrency_gateCannotReachTheCurrencyInFlight() public {
        CurrencyProbingOracleGate probe = new CurrencyProbingOracleGate(IViFiCore(address(core)), CCY, OPENING_RATE);
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.oracleGate = address(probe);

        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        assertTrue(probe.probed(), "the gate ran");
        assertEq(probe.observedRevertSelector(), Errors.VFC__NotVFiat.selector, "currency not addressable mid-genesis");
        // The registration still lands whole: the probe changed nothing.
        _assertRow(
            GenesisRowExpected({
                sU: PROVISION,
                sR: PROVISION,
                sF: 1_800e18,
                xR: PROVISION,
                yF: 1_000e18,
                zF: 800e18,
                hU: 0,
                eU: PROVISION
            })
        );
        core.checkVfe(CCY);
    }

    /// @dev The opening print is a rate acceptance, and an indexer following
    /// `Poked` would otherwise never see a currency's first rate.
    function test_registerCurrency_emitsTheOpeningPrint() public {
        vm.expectEmit(address(core));
        emit IViFiCore.Poked(CCY, OPENING_RATE);

        vm.prank(GOVERNANCE);
        core.registerCurrency(_params(wrapperToken));
    }

    /// @dev CM erratum E-10 in its integer form. `iR != 0` passes here, but the
    /// product floors to nothing, and a book born at `Y_F = 0` quotes nothing
    /// and cannot be reseeded.
    function test_registerCurrency_rejectsPremiumThatFloorsToZero() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.uVifi = 5;
        p.iR = 1e17;

        // Named apart from the `iR == 0` guard: the input that failed is the
        // pair, and raising the provision repairs it as surely as raising `iR`.
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__PremiumFlooredToZero.selector, 5, 1e17));
        _assertRegistrationRolledBack();
    }

    /// @dev The address-shape guard admits `bytes32(0)` - which is also the
    /// volatile branch's sentinel - and every other codeless address. Both reach
    /// `decimals()`, so the guard names the failing input rather than leaving a
    /// Curator with a bare decode panic.
    function test_registerCurrency_rejectsCodelessWrapperToken() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.wrapper = bytes32(0);

        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__InvalidWrapperToken.selector, address(0)));
        _assertRegistrationRolledBack();
    }

    function test_registerCurrency_rejectsInfeasibleGenesisBeforePersistentWrites() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.iR = 19e18;

        vm.expectRevert(abi.encodeWithSelector(Errors.LIFECYCLE__InfeasibleGenesis.selector, 1_800e18, 1_900e18));
        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        _assertRegistrationRolledBack();
    }

    function test_registerCurrency_capturesWrapperScale() public {
        MockToken token18 = new MockToken("RWA18", "R18", 18);
        DataTypes.RegistrationParams memory p = _params(token18);

        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        assertEq(core.bookScaleOf(CCY, p.wrapper), 1);
    }

    function test_registerCurrency_rejectsWrapperAbove18Decimals() public {
        MockToken token19 = new MockToken("RWA19", "R19", 19);

        vm.expectRevert(Errors.Money__DecimalsTooLarge.selector);
        vm.prank(GOVERNANCE);
        core.registerCurrency(_params(token19));
    }

    function test_registerCurrency_rejectsWrapperWhoseDecimalsRevert() public {
        RevertingDecimalsToken revertingWrapper = new RevertingDecimalsToken();
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.wrapper = bytes32(uint256(uint160(address(revertingWrapper))));

        vm.expectRevert(DecimalsUnavailable.selector);
        vm.prank(GOVERNANCE);
        core.registerCurrency(p);
    }

    function test_registerCurrency_insufficientFloatRollsBackAllState() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.uVifi = INITIAL_FLOAT + 1;

        vm.expectRevert(
            abi.encodeWithSelector(Errors.AIRLOCK__InsufficientFloat.selector, INITIAL_FLOAT + 1, INITIAL_FLOAT)
        );
        vm.prank(GOVERNANCE);
        core.registerCurrency(p);

        _assertRegistrationRolledBack();
    }

    function test_registerCurrency_enforcesAdmissionBounds() public {
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.ccy = bytes32(uint256(uint160(address(1))));
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__CurrencyIdAddressShaped.selector, p.ccy));

        p = _params(wrapperToken);
        p.wrapper = bytes32(uint256(1) << 160);
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__WrapperKeyNotAddressShaped.selector, p.wrapper)
        );

        p = _params(wrapperToken);
        p.fiatProxy = address(0xDEAD);
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__InvalidFiatProxy.selector, p.fiatProxy));

        p = _params(wrapperToken);
        p.fiatProxy = address(0);
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__InvalidFiatProxy.selector, address(0)));

        p = _params(wrapperToken);
        p.issuer = address(0);
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__ZeroIssuer.selector));

        p = _params(wrapperToken);
        p.oracleGate = address(0xDEAD);
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__InvalidOracleGate.selector, p.oracleGate));

        p = _params(wrapperToken);
        p.iR = 0;
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__ZeroPremium.selector));

        p = _params(wrapperToken);
        p.gamma = 501;
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__GammaAboveRange.selector, 501, 500));

        p = _params(wrapperToken);
        p.alphaShare = 10_001;
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__AlphaShareAboveRange.selector, 10_001, 10_000)
        );

        p = _params(wrapperToken);
        p.aSS = 0;
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__AmplificationOutOfRange.selector, 0, 1, 1_000_000)
        );

        p = _params(wrapperToken);
        p.aSS = 1_000_001;
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__AmplificationOutOfRange.selector, 1_000_001, 1, 1_000_000)
        );

        p = _params(wrapperToken);
        p.fSS = 101;
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__StableFeeAboveRange.selector, 101, 100));

        p = _params(wrapperToken);
        p.tau = 1 days - 1;
        _expectRegistrationRevert(
            p,
            abi.encodeWithSelector(
                Errors.LIFECYCLE__CooldownOutOfRange.selector, uint64(1 days - 1), uint64(1 days), uint64(365 days)
            )
        );

        p = _params(wrapperToken);
        p.tau = 365 days + 1;
        _expectRegistrationRevert(
            p,
            abi.encodeWithSelector(
                Errors.LIFECYCLE__CooldownOutOfRange.selector, uint64(365 days + 1), uint64(1 days), uint64(365 days)
            )
        );

        p = _params(wrapperToken);
        p.gateConfig.tauStale = 0;
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__ZeroStalenessThreshold.selector));

        p = _params(wrapperToken);
        p.zeta = WAD;
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__BufferOutOfRange.selector, WAD));

        p = _params(wrapperToken);
        p.params.rrMax = WAD - 1;
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__ReserveRatioOutOfRange.selector, WAD - 1, WAD, 1_000e18)
        );

        p = _params(wrapperToken);
        p.params.rrMax = 1_000e18 + 1;
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__ReserveRatioOutOfRange.selector, 1_000e18 + 1, WAD, 1_000e18)
        );

        p = _params(wrapperToken);
        p.params.fundingN = 0;
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__UnsupportedFundingExponent.selector, 0, 1)
        );

        // Rejected for the same reason zero is: `VARQ.issuance` binds n = 1, so
        // any other value stores a curve the currency does not price on.
        p = _params(wrapperToken);
        p.params.fundingN = 2;
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__UnsupportedFundingExponent.selector, 2, 1)
        );

        p = _params(wrapperToken);
        p.wrapper = bytes32(uint256(uint160(address(usdc))));
        _expectRegistrationRevert(
            p, abi.encodeWithSelector(Errors.LIFECYCLE__WrapperNotDistinct.selector, address(usdc), address(usdc))
        );

        p = _params(wrapperToken);
        p.wrapper = bytes32(uint256(uint160(address(fiatProxy))));
        _expectRegistrationRevert(
            p,
            abi.encodeWithSelector(
                Errors.LIFECYCLE__WrapperNotDistinct.selector, address(fiatProxy), address(fiatProxy)
            )
        );

        p = _params(wrapperToken);
        p.uUser = 1;
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__IssuerLegDeferred.selector, 1));

        p = _params(wrapperToken);
        p.uVifi = 0;
        _expectRegistrationRevert(p, abi.encodeWithSelector(Errors.LIFECYCLE__ZeroVaultProvision.selector));
    }

    function test_fuzz_registerCurrency_preservesGenesisIdentities(
        uint256 provision,
        uint256 zeta,
        uint256 openingRate,
        uint256 issuerRate
    ) public {
        provision = bound(provision, 1, INITIAL_FLOAT);
        zeta = bound(zeta, 0, WAD - 1);
        openingRate = bound(openingRate, WAD, 100e18);
        issuerRate = bound(issuerRate, WAD, 100e18);

        core.seedFloat(provision);
        gate.setNextRate(openingRate);
        DataTypes.RegistrationParams memory p = _params(wrapperToken);
        p.uVifi = provision;
        p.zeta = zeta;
        p.iR = issuerRate;

        uint256 buffer = Math.mulDiv(provision, zeta, WAD);
        uint256 reserve = provision - buffer;
        uint256 fiatSupply = Math.mulDiv(reserve, openingRate, WAD);
        uint256 parallelFiat = Math.mulDiv(reserve, issuerRate, WAD);

        vm.prank(GOVERNANCE);
        if (fiatSupply < parallelFiat) {
            vm.expectRevert(
                abi.encodeWithSelector(Errors.LIFECYCLE__InfeasibleGenesis.selector, fiatSupply, parallelFiat)
            );
            core.registerCurrency(p);
            return;
        }
        core.registerCurrency(p);

        _assertFuzzGenesis(provision, reserve, fiatSupply, parallelFiat, openingRate, issuerRate);
        core.checkVfe(CCY);
    }

    function _assertFuzzGenesis(
        uint256 provision,
        uint256 reserve,
        uint256 fiatSupply,
        uint256 parallelFiat,
        uint256 openingRate,
        uint256 issuerRate
    ) internal view {
        _assertRow(
            GenesisRowExpected({
                sU: provision,
                sR: reserve,
                sF: fiatSupply,
                xR: reserve,
                yF: parallelFiat,
                zF: fiatSupply - parallelFiat,
                hU: 0,
                eU: provision
            })
        );
        uint256 priceBand = Math.ceilDiv(WAD, reserve) + 1;
        assertLe(openingRate - Math.mulDiv(fiatSupply, WAD, reserve), priceBand);
        assertLe(issuerRate - Math.mulDiv(parallelFiat, WAD, reserve), priceBand);
    }

    function _params(MockToken wrapper) internal view returns (DataTypes.RegistrationParams memory p) {
        p = DataTypes.RegistrationParams({
            ccy: CCY,
            wrapper: bytes32(uint256(uint160(address(wrapper)))),
            issuer: ISSUER,
            fiatProxy: address(fiatProxy),
            oracleGate: address(gate),
            gateConfig: DataTypes.OracleGateConfig({b: 0.05e18, m: 0.1e18, tauO: 30 minutes, tauStale: 1 days}),
            iR: ISSUER_RATE,
            zeta: 0,
            uVifi: PROVISION,
            uUser: 0,
            gamma: 30,
            alphaShare: 6_000,
            aSS: 1_000,
            fSS: 5,
            tau: 7 days,
            params: DataTypes.CurrencyParams({rrMax: 2e18, fundingN: 1, deployEpochCap: 25e18})
        });
    }

    function _assertConfiguration(DataTypes.RegistrationParams memory p, uint256 expectedScale) internal view {
        DataTypes.RegistrationConfig memory config = core.registrationConfigOf(CCY);
        assertEq(config.issuer, p.issuer);
        assertEq(config.iR, p.iR);
        assertEq(config.oracleGate, p.oracleGate);
        assertEq(config.gateConfig.b, p.gateConfig.b);
        assertEq(config.gateConfig.m, p.gateConfig.m);
        assertEq(config.gateConfig.tauO, p.gateConfig.tauO);
        assertEq(config.gateConfig.tauStale, p.gateConfig.tauStale);
        assertEq(config.fiatProxy, p.fiatProxy);
        assertEq(config.gamma, p.gamma);
        assertEq(config.alphaShare, p.alphaShare);

        DataTypes.CurrencyParams memory params = core.currencyParamsOf(CCY);
        assertEq(params.rrMax, p.params.rrMax);
        assertEq(params.fundingN, p.params.fundingN);
        assertEq(params.deployEpochCap, p.params.deployEpochCap);

        DataTypes.BookConfig memory book = core.bookConfigOf(CCY, p.wrapper);
        assertEq(book.aSS, p.aSS);
        assertEq(book.fSS, p.fSS);
        assertEq(book.tau, p.tau);
        assertEq(core.bookScaleOf(CCY, p.wrapper), expectedScale);
    }

    function _assertRow(GenesisRowExpected memory expected) internal view {
        (uint256 sU, uint256 sR, uint256 sF, uint256 xR, uint256 yF, uint256 zR, uint256 zF, uint256 hU, uint256 eU) =
            core.row(CCY);
        assertEq(sU, expected.sU);
        assertEq(sR, expected.sR);
        assertEq(sF, expected.sF);
        assertEq(xR, expected.xR);
        assertEq(yF, expected.yF);
        assertEq(zR, 0);
        assertEq(zF, expected.zF);
        assertEq(hU, expected.hU);
        assertEq(eU, expected.eU);
    }

    function _expectRegistrationRevert(DataTypes.RegistrationParams memory p, bytes memory expected) internal {
        vm.expectRevert(expected);
        vm.prank(GOVERNANCE);
        core.registerCurrency(p);
    }

    function _assertRegistrationRolledBack() internal view {
        assertEq(core.registrationConfigOf(CCY).fiatProxy, address(0));
        assertEq(core.currencyCount(), 0);
        assertEq(core.floatOf(), INITIAL_FLOAT);
    }
}
