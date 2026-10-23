// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";

/// @notice The Issuer pays the 10% genesis USDC leg and the float pays the other 90% (issue #336,
/// vificore section 7.1: `U_vifi = (1 - iota) * Delta^gen_U`, `U_issuer = iota * Delta^gen_U`).
contract IssuerStakeTest is ForkFixture {
    MetaVifi internal core;
    ViFiFactory internal factory;

    uint256 internal constant FLOAT = 1_000_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    // I_R is 5% of the fixture gate genesis rate, as in `VifiKeeper.t.sol`.
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 1_000;

    function setUp() public override {
        super.setUp();
        core = _deployGovernedCore(RR_MAX);
        core.setVault(lp);
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);

        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), FLOAT);
        core.putFloat(FLOAT);
        vm.stopPrank();
    }

    function _params(uint256 provision, uint256 premium, uint256 buffer)
        internal
        returns (ViFiFactory.CurrencyParams memory)
    {
        return ViFiFactory.CurrencyParams({
            currencyName: "NGN",
            rwaFiat: Addresses.CNGN,
            rateSource: _gateFor("NGN"),
            issuer: issuer,
            provision: provision,
            premium: premium,
            buffer: buffer,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    function _usdc(address who) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(who);
    }

    /// @dev Canon Example 5 with `Delta^gen_U = 100,000`: the float falls by 90,000, the Issuer's
    /// USDC falls by 10,000 and lands on the core, the entry books `S_U = 100,000`, and the vault's
    /// `navL()` does not move. Before issue #336 the float paid all 100,000 and `navL()` fell by 10,000.
    function test_genesis_splitsTheProvisionBetweenTheFloatAndTheIssuer() public {
        uint256 uIssuer = GenesisMath.issuerUsdc(PROVISION);
        assertEq(uIssuer, 10_000e6, "U_issuer is a tenth of the provision");
        uint256 aUBefore = core.aU();
        uint256 navBefore = core.navL();
        uint256 issuerBefore = _usdc(issuer);
        uint256 coreBefore = _usdc(address(core));

        bytes32 id = _admit(_params(PROVISION, PREMIUM, BUFFER));

        assertEq(aUBefore - core.aU(), PROVISION - uIssuer, "the float pays U_vifi, 90,000");
        assertEq(issuerBefore - _usdc(issuer), uIssuer, "the Issuer pays U_issuer, 10,000");
        assertEq(_usdc(address(core)) - coreBefore, uIssuer, "and exactly that lands on the core");
        assertEq(core.currency(id).sU, PROVISION, "S_U is the whole provision");
        assertApproxEqAbs(core.navL(), navBefore, 1, "the vault's navL() does not fall across genesis");
    }

    /// @dev The ceiling is `A_U >= U_vifi`, not `A_U >= Delta^gen_U`: a provision larger than the
    /// deployable float is admitted when the float's own leg fits.
    function test_registerCurrency_admitsAProvisionLargerThanTheDeployableFloat() public {
        uint256 provision = 1_050_000e6;
        uint256 ceiling = core.deployableFloat();
        assertGt(provision, ceiling, "the whole provision does not fit the deployable float");
        assertLe(provision - GenesisMath.issuerUsdc(provision), ceiling, "the float leg does");

        bytes32 id = _admit(_params(provision, PREMIUM, BUFFER));

        assertEq(core.currency(id).sU, provision, "admitted at the full provision");
    }

    /// @dev The birth check: a genesis that leaves `navL()` lower than it found it reverts. The
    /// stake tests above pin that a correct genesis does not fall; this pins the comparator, that
    /// the keeper refuses one that does. `navL()` is mocked to answer the keeper's two reads in
    /// order. That the real genesis cannot reach it is the job of the fuzz below.
    function test_createCurrency_revertsWhenGenesisLowersNavL() public {
        ViFiFactory.CurrencyParams memory p = _params(PROVISION, PREMIUM, BUFFER);
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        bytes[] memory reads = new bytes[](2);
        reads[0] = abi.encode(uint256(1_000e6));
        reads[1] = abi.encode(uint256(1_000e6 - 2));
        vm.mockCalls(address(core), abi.encodeCall(MetaVifi.navL, ()), reads);

        vm.expectRevert(abi.encodeWithSelector(VifiKeeper.GenesisDilutesVault.selector, 1_000e6, 1_000e6 - 2));
        keeper.createCurrency(p, permit);
    }

    /// @dev The tolerance is one unit, for the floor in `navL()`: a fall of exactly one still passes.
    function test_createCurrency_toleratesTheRoundingFloor() public {
        ViFiFactory.CurrencyParams memory p = _params(PROVISION, PREMIUM, BUFFER);
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        bytes[] memory reads = new bytes[](2);
        reads[0] = abi.encode(uint256(1_000e6));
        reads[1] = abi.encode(uint256(1_000e6 - 1));
        vm.mockCalls(address(core), abi.encodeCall(MetaVifi.navL, ()), reads);

        keeper.createCurrency(p, permit);
    }

    /// @dev The stake is backed: `navL()` reads no balance, so a netted debit with no matching pull
    /// would pass the birth check above. The keeper compares the core's USDC before and after the
    /// pull instead. The balance read is mocked flat, as a USDC that took the whole transfer as a
    /// fee would show it.
    function test_createCurrency_revertsWhenTheStakeDoesNotArrive() public {
        ViFiFactory.CurrencyParams memory p = _params(PROVISION, PREMIUM, BUFFER);
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);
        vm.mockCall(Addresses.USDC, abi.encodeCall(IERC20.balanceOf, (address(core))), abi.encode(_usdc(address(core))));

        vm.expectRevert(
            abi.encodeWithSelector(VifiKeeper.IssuerStakeShort.selector, GenesisMath.issuerUsdc(PROVISION), 0)
        );
        keeper.createCurrency(p, permit);
    }

    /// @dev `issuerUsdc` rounds up (the Issuer pays at least `iota * Delta`, by under one unit), and
    /// the float leg `draw + hub - U_issuer` is within one unit of the exact 90% for any provision
    /// from two raw units up. At one raw unit with a buffer, the floors in `draw` and `hub` are both
    /// zero, under the stake of one, and `registerCurrency` reverts on the subtraction.
    function testFuzz_issuerUsdc_roundsUpAndLeavesTheFloatItsNinetyPercent(uint256 provision, uint256 buffer)
        public
        pure
    {
        provision = bound(provision, 2, type(uint64).max);
        buffer = bound(buffer, 0, 0.99e18);

        uint256 uIssuer = GenesisMath.issuerUsdc(provision);
        assertGe(uIssuer * 1e18, GenesisMath.IOTA * provision, "U_issuer is at least iota * Delta");
        assertLt(uIssuer * 1e18, GenesisMath.IOTA * provision + 1e18, "and under one unit above it");

        uint256 wad = provision * 1e12;
        uint256 draw = Math.mulDiv(1e18 - buffer, wad, 1e18) / 1e12;
        uint256 hub = Math.mulDiv(buffer, wad, 1e18) / 1e12;
        assertGe(draw + hub, uIssuer, "the entry books at least the stake, so the float leg cannot underflow");
        uint256 uVifi = draw + hub - uIssuer;
        assertEq(uIssuer + uVifi, draw + hub, "the two legs sum to what the entry books");
        assertApproxEqAbs(uVifi, provision - uIssuer, 1, "and the float leg is the exact 90% to one unit");
    }

    /// @dev Over the genesis inputs the Curator controls, a genesis never lowers `navL()` by more
    /// than the keeper's one-unit tolerance. The keeper reverts if it does, so a run that completes
    /// is the proof, and the explicit bounds below state the same claim outside the keeper. The
    /// entry rises by up to two units, from the floors the float keeps. Each run mines two hooks
    /// and builds a currency on the fork, so the cap is per profile.
    /// forge-config: default.fuzz.runs = 50
    /// forge-config: pr.fuzz.runs = 500
    /// forge-config: ci.fuzz.runs = 1000
    /// forge-config: nightly.fuzz.runs = 2000
    function testFuzz_genesis_neverLowersNavL(uint256 provision, uint256 buffer, uint256 premium) public {
        provision = bound(provision, 10_000e6, 400_000e6);
        // Past a buffer of about 0.75 the premium ceiling falls under `O_R + I_R` (`Infeasible`).
        buffer = bound(buffer, 0, 0.5e18);
        premium = bound(premium, NGN_GENESIS_RATE / 100, NGN_GENESIS_RATE / 10);
        uint256 navBefore = core.navL();

        _admit(_params(provision, premium, buffer));

        assertGe(core.navL() + 1, navBefore, "navL() does not fall across genesis");
        assertLe(core.navL(), navBefore + 2, "and rises by no more than the floors the float keeps");
    }
}
