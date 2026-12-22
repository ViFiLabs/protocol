// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Vm} from "@forge-std/Vm.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {BackingBound} from "test/BackingBound.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Pins the accepted bound on the termination claim rate. The rate `D = pR + rho` is locked once when the
/// close executes, with `rho` read from the vpAMM spot at that moment, and every FT holder claims at that one rate.
/// An expansion before the close therefore moves the rate for all holders alike. The vault bears the effect: the
/// rate cannot fall below `pR`, so the claims grow by at most `rho / (pR + rho)` of what they come to afterwards.
/// @dev This is an acceptance test, not a fail-before pass-after regression. No code changed; the suite fixes what
/// the owner accepted, so a later change that widens the effect, narrows it to nothing, or gives one holder a better
/// rate than another fails here. Every scenario runs the same state twice from one snapshot: once with no trade
/// (the baseline) and once after an outsider expands, then compares the vault's take.
/// @dev The fixture is `Realization.t.sol`'s: one funded NGN currency at the pinned fork block, opened at a 5%
/// premium, whose Issuer took its genesis book out as FT and whose theta clock then ran out the grace window. The
/// launch scenarios use a provision of 1,000,000 per VFE and two live currencies.
contract TerminationLockBoundTest is ForkFixture {
    enum Door {
        Enforce, // permissionless `enforceTermination` once the breach stood a grace window
        Govern // Guardian co-sign, then the Curator's `declareTermination`
    }

    struct Scenario {
        uint256 provision;
        uint256 gamma;
        uint256 mintIn;
        uint256 hubPush;
        uint256 currencies; // 1 or 2 live
        bool raise; // a covering raise thinned the vpAMM first
        bool bystander; // a third holder expanded before the snapshot
        Door door;
    }

    struct Res {
        uint256 pR0; // protocol rate before the trade
        uint256 rho0; // vpAMM premium before the trade
        uint256 pR1; // protocol rate just before the attack-branch close
        uint256 rho1; // vpAMM premium just before the attack-branch close
        uint256 d0; // locked rate, baseline
        uint256 d1; // locked rate, attack
        uint256 take0; // vault take, baseline
        uint256 take1; // vault take, attack
        uint256 wF1; // circulating fiat the attack-branch close sized the claims on
        uint256 claims1; // what the attack-branch close left in escrow for the holders
        uint256 ftIssuer;
        uint256 usdcIssuer;
        uint256 ftAttacker;
        uint256 usdcAttacker;
        uint256 ftBystander;
        uint256 usdcBystander;
    }

    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PAD = PROVISION / 50;
    uint256 internal constant ZETA_HALF = 0.5e18;
    uint256 internal constant ALPHA_60PCT = 6_000;
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;
    // I_R at the pinned block: O_R = 1e26/75018 less the 5% premium, so rho = pR / 20 at genesis
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant GAMMA_20_BPS = 0.002e18;
    uint256 internal constant GAMMA_30_BPS = 0.003e18;

    // The fixture's entry volume and hub push, and the same ratios at launch size (10x), USDC 6 dp
    uint256 internal constant MINT_IN = 10_000e6;
    uint256 internal constant HUB_PUSH = 400e6;
    uint256 internal constant LAUNCH_PROVISION = 1_000_000e6;
    uint256 internal constant LAUNCH_MINT_IN = 100_000e6;
    uint256 internal constant LAUNCH_HUB_PUSH = 4_000e6;

    uint256 internal constant BYSTANDER_USDC = 5_000e6;

    // The relative band a pinned loss must stay in, 1%: it holds the order of the effect, not a rounding unit
    uint256 internal constant LOSS_BAND = 0.01e18;

    // The rate the expansion may move by, as a share of 1e18: the supplies it mints round, so a small expansion moves
    // the rate by a few wei of a rate near 1e21, far under a millionth of a millionth
    uint256 internal constant PR_DRIFT_REL = 1e6;

    // The pure rate transfer reaches this share of the ceiling at the peak sizes: the lock cannot fall below pR
    uint256 internal constant TIGHT_PCT = 90;

    MetaVifiHarness internal meta;
    ViFiLens internal lens;
    ERC4626Adapter internal adapter;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ssAMMHook internal hook;
    address internal rateSource;
    bytes32 internal idA;

    address internal attacker = makeAddr("attacker");
    address internal bystander = makeAddr("bystander");

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        // last, so the fixture deploys every other contract at the address it did before the lens existed
        lens = _deployLens(meta);
    }

    /*  fixture, `Realization.t.sol`'s with the provision and gamma as variables  */

    function _fixture(uint256 gamma) internal pure returns (Scenario memory s) {
        s.provision = PROVISION;
        s.gamma = gamma;
        s.mintIn = MINT_IN;
        s.hubPush = HUB_PUSH;
        s.currencies = 1;
    }

    function _launch(uint256 gamma) internal pure returns (Scenario memory s) {
        s.provision = LAUNCH_PROVISION;
        s.gamma = gamma;
        s.mintIn = LAUNCH_MINT_IN;
        s.hubPush = LAUNCH_HUB_PUSH;
        s.currencies = 2;
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _funded(Scenario memory s, string memory name) internal returns (bytes32 id) {
        _fillFloat(s.provision + s.provision / 50);
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: name,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(name, rateSource),
                issuer: issuer,
                provision: s.provision,
                premium: PREMIUM,
                buffer: ZETA_HALF,
                gamma: s.gamma,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        fundUSDC(address(this), s.mintIn);
        IERC20(Addresses.USDC).transfer(address(meta), s.mintIn);
        meta.exposed_mint(id, s.mintIn);
        meta.pushToHub(id, s.hubPush);
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    function _vaultClaim(bytes32[] memory ids) internal view returns (uint256 total) {
        total = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            total += c.hU + c.qU + _cU(meta, ids[i]);
        }
    }

    // The venue loses value until the loss passes the vault claim by the liquid capacity, and the raise realizes it
    function _coveringRaise(bytes32[] memory ids) internal {
        uint256 residual = _vaultClaim(ids) + lens.liquidCapacityTotal() * 95 / 100;
        vm.mockCall(
            address(adapter.vault()),
            abi.encodeWithSelector(IERC4626.previewRedeem.selector),
            abi.encode(BackingBound.mU(meta, ids) - _idle() - residual)
        );
        keeper.realizeForLoss();
        require(!meta.currency(ids[0]).terminated, "raise terminated the currency");
    }

    // Opens the currencies, brings idA due for the door, and seats the optional third holder
    function _prepare(Scenario memory s) internal {
        // The venue mock of an earlier covering raise survives a state revert
        vm.clearMockedCalls();
        hookTau = 1 days;
        idA = _funded(s, "NGN");
        bytes32[] memory ids = new bytes32[](s.currencies);
        ids[0] = idA;
        if (s.currencies == 2) ids[1] = _funded(s, "GHS");
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        if (s.raise) _coveringRaise(ids);
        if (s.door == Door.Enforce) {
            _exitGenesisBook(meta, idA);
            keeper.enforceTermination(idA); // starts the theta clock
            vm.warp(block.timestamp + GRACE_WINDOW + 1);
        } else {
            address guardian = makeAddr("guardian");
            governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
            vm.prank(guardian);
            meta.cosignTermination(idA);
        }
        if (s.bystander) {
            fundUSDC(address(router), BYSTANDER_USDC);
            router.expansion(idA, BYSTANDER_USDC, bystander);
        }
    }

    function _close(Door door) internal returns (uint256 take, uint256 wF) {
        vm.recordLogs();
        if (door == Door.Enforce) {
            DataTypes.ThetaOutcome outcome;
            (outcome, take) = keeper.enforceTermination(idA);
            require(outcome == DataTypes.ThetaOutcome.Closed, "not closed");
        } else {
            address curator = makeAddr("curator");
            governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
            vm.prank(curator);
            take = keeper.declareTermination(idA);
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == ITerminator.Terminated.selector) {
                (, wF,) = abi.decode(logs[i].data, (uint256, uint256, uint256));
            }
        }
    }

    function _claimAll(address who) internal returns (uint256 ft, uint256 usdc) {
        ft = meta.currency(idA).ft.balanceOf(who);
        if (ft > 0) {
            vm.prank(who);
            usdc = meta.claimFiat(idA, ft);
        }
    }

    /// @dev One scenario: the no-trade baseline and the attack branch, both from one snapshot after the setup. The
    /// attacker is an address with no FT that expands `usdcIn` before the close and claims all it receives.
    function _run(Scenario memory s, uint256 usdcIn) internal returns (Res memory r) {
        _prepare(s);
        uint256 snap = vm.snapshotState();

        r.pR0 = _pR(meta, idA);
        r.rho0 = _rho(meta, idA);
        (r.take0,) = _close(s.door);
        r.d0 = meta.currency(idA).lockedD;
        vm.revertToState(snap);

        fundUSDC(address(router), usdcIn);
        router.expansion(idA, usdcIn, attacker);
        r.pR1 = _pR(meta, idA);
        r.rho1 = _rho(meta, idA);
        (r.take1, r.wF1) = _close(s.door);
        r.d1 = meta.currency(idA).lockedD;
        r.claims1 = Math.mulDiv(r.wF1, 1e6, r.d1, Math.Rounding.Ceil);
        (r.ftIssuer, r.usdcIssuer) = _claimAll(issuer);
        (r.ftAttacker, r.usdcAttacker) = _claimAll(attacker);
        (r.ftBystander, r.usdcBystander) = _claimAll(bystander);
    }

    /*  the bound  */

    // What the lock moving alone adds to the claims: the same circulating fiat claimed at the attack rate and at the
    // baseline rate
    function _pureTransfer(Res memory r) internal pure returns (uint256) {
        return r.claims1 - Math.mulDiv(r.wF1, 1e6, r.d0, Math.Rounding.Ceil);
    }

    // The most the rate can move the claims: it cannot fall below pR, so the claims grow by at most
    // rho / (pR + rho) of what they come to after the move. A unit covers the rounding of the two claims
    function _ceiling(Res memory r) internal pure returns (uint256) {
        return Math.mulDiv(r.claims1, r.rho0, r.pR1 + r.rho0) + 1;
    }

    function _loss(Res memory r) internal pure returns (int256) {
        return int256(r.take0) - int256(r.take1);
    }

    // The vault's take falls by no more than the ceiling, and the pure rate transfer stays under it too
    function _assertBounded(Res memory r, uint256 pRDriftRel) internal pure {
        assertApproxEqRel(r.pR1, r.pR0, pRDriftRel, "the expansion leaves the protocol rate alone at parity");
        assertLe(_pureTransfer(r), _ceiling(r), "the rate transfer exceeds rho / (pR + rho) of the claims");
        assertLe(_loss(r), int256(_ceiling(r)), "the vault's take falls by more than rho / (pR + rho) of the claims");
    }

    // The bound is reached: the lock lands within TIGHT_PCT of the ceiling, and the vault does lose
    function _assertTight(Res memory r) internal pure {
        assertGt(_loss(r), 0, "the vault loses nothing, the effect is gone");
        assertGe(_pureTransfer(r) * 100, _ceiling(r) * TIGHT_PCT, "the rate transfer is far from the ceiling");
    }

    // The sweep's largest loss sits at index peak, so the sizes straddle the maximum
    function _assertPeak(Res[] memory out, uint256 peak) internal pure {
        for (uint256 i = 0; i < out.length; i++) {
            if (i != peak) assertGt(_loss(out[peak]), _loss(out[i]), "the peak is not the largest loss");
        }
    }

    // A holder's claim is its FT at the one locked rate, rounded down, and its USDC per whole FT matches the
    // locked rate's within one raw unit
    function _assertPerFt(uint256 ft, uint256 usdc, uint256 lockedD, string memory who) internal pure {
        assertGt(ft, 0, who);
        assertEq(usdc, Math.mulDiv(ft, 1e18, lockedD) / 1e12, who);
        uint256 perFt = Math.mulDiv(usdc, 1e18, ft);
        uint256 atLockedD = Math.mulDiv(1e18, 1e18, lockedD) / 1e12;
        assertApproxEqAbs(perFt, atLockedD, 1, who);
    }

    function _sweep(Scenario memory s, uint256[] memory sizes) internal returns (Res[] memory out) {
        out = new Res[](sizes.length);
        uint256 s0 = vm.snapshotState();
        for (uint256 i = 0; i < sizes.length; i++) {
            out[i] = _run(s, sizes[i]);
            _assertBounded(out[i], 0);
            vm.revertToState(s0);
            s0 = vm.snapshotState();
        }
    }

    function _sizes(uint256 a, uint256 b, uint256 c, uint256 d, uint256 e) internal pure returns (uint256[] memory x) {
        x = new uint256[](5);
        x[0] = a;
        x[1] = b;
        x[2] = c;
        x[3] = d;
        x[4] = e;
    }

    /*  (a) one rate for every holder  */

    function test_terminate_everyHolderClaimsAtTheSameLockedRate() public {
        Scenario memory s = _fixture(GAMMA_30_BPS);
        s.bystander = true;
        Res memory r = _run(s, 200_000e6);

        // The close read rho at the moment it ran: the expansion moved the rate for the holders alike
        assertEq(r.d0, r.pR0 + r.rho0, "baseline rate is pR + rho at the close");
        assertEq(r.d1, r.pR1 + r.rho1, "attack rate is pR + rho at the close");
        assertLt(r.d1, r.d0, "the expansion lowered the rate");
        assertLt(r.rho1, r.rho0, "the expansion lowered rho");

        _assertPerFt(r.ftIssuer, r.usdcIssuer, r.d1, "issuer");
        _assertPerFt(r.ftAttacker, r.usdcAttacker, r.d1, "attacker");
        _assertPerFt(r.ftBystander, r.usdcBystander, r.d1, "bystander");
        // The attacker's USDC per FT is the Issuer's and the bystander's
        uint256 perFtIssuer = Math.mulDiv(r.usdcIssuer, 1e18, r.ftIssuer);
        assertApproxEqAbs(Math.mulDiv(r.usdcAttacker, 1e18, r.ftAttacker), perFtIssuer, 1, "attacker vs issuer");
        assertApproxEqAbs(Math.mulDiv(r.usdcBystander, 1e18, r.ftBystander), perFtIssuer, 1, "bystander vs issuer");
    }

    function test_terminate_everyHolderClaimsAtTheSameLockedRateThroughTheGovernanceDoor() public {
        Scenario memory s = _fixture(GAMMA_30_BPS);
        s.door = Door.Govern;
        s.bystander = true;
        Res memory r = _run(s, 200_000e6);

        assertEq(r.d1, r.pR1 + r.rho1, "attack rate is pR + rho at the close");
        assertLt(r.d1, r.d0, "the expansion lowered the rate");
        _assertPerFt(r.ftAttacker, r.usdcAttacker, r.d1, "attacker");
        _assertPerFt(r.ftBystander, r.usdcBystander, r.d1, "bystander");
        assertApproxEqAbs(
            Math.mulDiv(r.usdcAttacker, 1e18, r.ftAttacker),
            Math.mulDiv(r.usdcBystander, 1e18, r.ftBystander),
            1,
            "attacker vs bystander"
        );
    }

    /*  (b) the vault's take falls by at most rho / (pR + rho) of the claims  */

    // Cyfrin's reproduction state: the 100k fixture at 30 bps, whose figures the report gives to the unit
    function test_vaultTake_fixtureGamma30IsBounded() public {
        Res[] memory out = _sweep(_fixture(GAMMA_30_BPS), _sizes(20_000e6, 60_000e6, 108_000e6, 200_000e6, 450_000e6));
        _assertPeak(out, 3);
        // The vault loses 1,473.81 USDC of a 100,498.78 take at a 200k expansion
        assertEq(_loss(out[3]), 1_473_812_009, "loss at 200k");
        assertEq(_loss(out[0]), 376_512_624, "loss at 20k");
        assertEq(_loss(out[4]), 1_167_489_215, "loss at 450k");
        _assertTight(out[3]);
    }

    function test_vaultTake_fixtureGamma20IsBounded() public {
        Res[] memory out = _sweep(_fixture(GAMMA_20_BPS), _sizes(20_000e6, 60_000e6, 108_000e6, 200_000e6, 450_000e6));
        _assertPeak(out, 3);
        assertApproxEqRel(_loss(out[3]), 1_674_491_759, LOSS_BAND, "loss at 200k");
        _assertTight(out[3]);
    }

    function test_vaultTake_afterACoveringRaiseGamma30IsBounded() public {
        Scenario memory s = _fixture(GAMMA_30_BPS);
        s.raise = true;
        Res[] memory out = _sweep(s, _sizes(29_000e6, 60_000e6, 121_000e6, 20_000e6, 300_000e6));
        _assertPeak(out, 1);
        // The vault loses 750.76 USDC of a 3,498.50 take at a 60k expansion, and 593.20 at 20k
        assertEq(_loss(out[1]), 750_758_991, "loss at 60k after a raise");
        assertEq(_loss(out[3]), 593_199_005, "loss at 20k after a raise");
        _assertTight(out[1]);
    }

    function test_vaultTake_afterACoveringRaiseGamma20IsBounded() public {
        Scenario memory s = _fixture(GAMMA_20_BPS);
        s.raise = true;
        Res[] memory out = _sweep(s, _sizes(29_000e6, 60_000e6, 121_000e6, 20_000e6, 300_000e6));
        _assertPeak(out, 1);
        assertApproxEqRel(_loss(out[1]), 810_964_141, LOSS_BAND, "loss at 60k after a raise");
        _assertTight(out[1]);
    }

    /*  (b2) what the spot lock costs the vault at every close, with nobody attacking  */

    // The most a close costs the vault, in bps of the closing currency's provision: the largest measured is 2.88%, at a
    // provision of 100,000 with 1,000,000 USDC of vFiat bought before the close
    uint256 internal constant CLOSE_COST_PROVISION_BPS = 300;

    // The most USDC an outside holder buys vFiat with before the close, the largest size measured
    uint256 internal constant MAX_HOLDER_BUY = 1_000_000e6;

    uint256 internal constant BPS = 10_000;

    // Provision, entry volume and hub push scale together, as the two measured shapes do
    uint256 internal constant COST_MINT_DIVISOR = 10;
    uint256 internal constant COST_HUB_PUSH_PER_MILLE = 4;
    uint256 internal constant PER_MILLE = 1_000;

    // Raw USDC units that cover the rounding of the two claims and of the mark
    uint256 internal constant COST_ROUNDING = 6;

    struct CloseCost {
        uint256 navBefore; // nav() just before the close, USDC 6 dp
        uint256 navAfter; // nav() just after it, USDC 6 dp
        uint256 spotClaim; // what the circulating fiat claims at the locked rate, USDC 6 dp
        uint256 exitValue; // what nav() marked the same fiat at before the close, USDC 6 dp
    }

    // One close with an outside holder who bought `usdcIn` of vFiat before it, reading the NAV on both sides
    function _closeCost(Scenario memory s, uint256 usdcIn) internal returns (CloseCost memory k) {
        _prepare(s);
        if (usdcIn != 0) {
            fundUSDC(address(router), usdcIn);
            router.expansion(idA, usdcIn, attacker);
        }
        DataTypes.Currency memory c = meta.currency(idA);
        (uint256 xR, uint256 yF) = VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
        uint256 wF = c.ft.totalSupply() - yF - c.zF;
        uint256 pR = _pR(meta, idA);
        k.spotClaim = Math.mulDiv(wF, 1e6, pR + _rho(meta, idA), Math.Rounding.Ceil);
        k.exitValue = Math.ceilDiv(ExitMath.optimalR(wF, xR, yF, pR), 1e12);
        k.navBefore = meta.nav() / 1e12;
        _close(s.door);
        k.navAfter = meta.nav() / 1e12;
    }

    /// @dev For any provision from 100,000 to 1,000,000 USDC, one or two live currencies, a fee of 20 to 30 bps, either
    /// door and any holder purchase up to 1,000,000 USDC (at most ten times the provision), a close at the spot lock
    /// costs the vault no more than the gap between what the circulating fiat claims at the lock and what nav()
    /// marked it at, and that stays under 3% of the provision. A governed close costs the whole gap
    /// @dev A run opens one or two currencies and closes one: 128 runs took 16 seconds, so the run count is capped
    /// per profile
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 1000
    /// forge-config: ci.fuzz.runs = 1000
    /// forge-config: nightly.fuzz.runs = 5000
    function test_fuzz_closeCost_staysInsideTheStatedBoundAtTheSpotLock(
        uint256 provisionSeed,
        uint256 gammaSeed,
        uint256 buySeed,
        bool govern,
        bool twoCurrencies
    ) public {
        Scenario memory s = _fixture(bound(gammaSeed, GAMMA_20_BPS, GAMMA_30_BPS));
        s.provision = bound(provisionSeed, PROVISION, LAUNCH_PROVISION);
        s.mintIn = s.provision / COST_MINT_DIVISOR;
        s.hubPush = s.provision * COST_HUB_PUSH_PER_MILLE / PER_MILLE;
        s.currencies = twoCurrencies ? 2 : 1;
        s.door = govern ? Door.Govern : Door.Enforce;
        uint256 usdcIn = bound(buySeed, 0, Math.min(MAX_HOLDER_BUY, s.provision * 10));

        CloseCost memory k = _closeCost(s, usdcIn);

        uint256 cost = k.navBefore > k.navAfter ? k.navBefore - k.navAfter : 0;
        uint256 gap = k.spotClaim - Math.min(k.spotClaim, k.exitValue);
        assertLe(cost, gap + COST_ROUNDING, "the cost exceeds the gap");
        if (govern) assertGe(cost + COST_ROUNDING, gap, "a governed close costs the whole gap");
        assertLe(cost * BPS, s.provision * CLOSE_COST_PROVISION_BPS, "the close costs more than 3% of the provision");
    }

    // Launch size: 1,000,000 per VFE, two live currencies, 20 bps, 5% premium
    function test_vaultTake_launchSizeGamma20IsBounded() public {
        Res[] memory out =
            _sweep(_launch(GAMMA_20_BPS), _sizes(200_000e6, 600_000e6, 1_080_000e6, 2_000_000e6, 4_500_000e6));
        _assertPeak(out, 3);
        // The peak is a 2M expansion: 16,220.17 USDC, 1.61% of the 1,005,024.07 take
        assertApproxEqRel(_loss(out[3]), 16_220_167_614, LOSS_BAND, "loss at 2M");
        assertApproxEqRel(out[3].take0, 1_005_024_073_958, LOSS_BAND, "take at 2M");
        _assertTight(out[3]);
    }

    function test_vaultTake_launchSizeGamma20ThroughTheGovernanceDoorIsBounded() public {
        Scenario memory s = _launch(GAMMA_20_BPS);
        s.door = Door.Govern;
        Res[] memory out = _sweep(s, _sizes(200_000e6, 600_000e6, 1_080_000e6, 2_000_000e6, 4_500_000e6));
        // Through the governance door the loss keeps growing to 4.5M
        _assertPeak(out, 4);
        assertApproxEqRel(_loss(out[3]), 18_344_917_594, LOSS_BAND, "loss at 2M");
        _assertTight(out[4]);
    }

    /*  (c) the bound over the whole range, fuzzed  */

    /// @dev For any fee rate from 1 to 50 bps, any expansion from a hundredth of the provision to four and a half
    /// times it, either door, with or without a covering raise first and with or without a bystander holder: the
    /// vault's take falls by no more than rho / (pR + rho) of the claims, the rate transfer stays under it too, and
    /// every holder claims at the one locked rate
    /// @dev A run opens a currency, two closes and three claims on the fork; 128 runs took 35 seconds, so the pr and
    /// ci profiles are capped there.
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 128
    /// forge-config: ci.fuzz.runs = 128
    /// forge-config: nightly.fuzz.runs = 512
    function test_fuzz_vaultTake_isBoundedOverTheFeeAndTheExpansionSize(
        uint256 gammaSeed,
        uint256 sizeSeed,
        bool raise,
        bool govern,
        bool withBystander
    ) public {
        Scenario memory s = _fixture(bound(gammaSeed, 0.0001e18, 0.005e18));
        s.raise = raise;
        s.door = govern ? Door.Govern : Door.Enforce;
        s.bystander = withBystander;
        uint256 usdcIn = bound(sizeSeed, PROVISION / 100, 450_000e6);

        Res memory r = _run(s, usdcIn);

        _assertBounded(r, PR_DRIFT_REL);
        assertEq(r.d1, r.pR1 + r.rho1, "the attack rate is pR + rho at the close");
        if (r.ftAttacker != 0) _assertPerFt(r.ftAttacker, r.usdcAttacker, r.d1, "attacker");
        if (r.ftBystander != 0) _assertPerFt(r.ftBystander, r.usdcBystander, r.d1, "bystander");
    }
}
