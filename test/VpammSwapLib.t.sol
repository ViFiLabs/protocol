// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice The core's own vpAMM swap leg, `VpammSwapLib`, driven through the harness.
/// @dev THESE TESTS MOVED RATHER THAN APPEARED. They were `Router.t.sol`'s
/// `test_swapRForF_*` and `test_swapFForRExactOut_*`, against the router's two core-gated
/// executors. Those executors are gone: the core holds v4's lock for its own vpAMM legs now,
/// which is what lets `VpammHook`'s door be `sender == i_core` instead of a trust assumption in
/// the permissionless router. The behaviour they pinned did not move with them -- the
/// constant-product fill, the no-residue settlement, the exact-output guarantee -- so it is
/// asserted here against the code that took it over.
/// @dev THE TWO `refusesANonCoreCaller` TESTS DID NOT MOVE AND ARE NOT REPLACED HERE. They
/// asserted `onlyMetaVifi` on a router function that no longer exists. Their successor is the
/// door itself: an outsider's `poolManager.swap` on a registered key reverting by name, which
/// is a stronger claim and belongs with the hook.
contract VpammSwapLibTest is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    address internal rateSource;

    /// @dev Above `PROVISION` by the buffer floor: `deployableFloat()` holds back `navL() / 100`
    /// and before any currency exists `navL()` IS this float, so a float seeded at exactly the
    /// provision refuses its own genesis. `p + p / 99` is the smallest seed that clears it.
    uint256 internal constant GENESIS_FLOAT = PROVISION + PROVISION / 99;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant MINT_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        // A real router is deliberately NOT bound. Nothing below reaches a router-gated path,
        // and binding one would suggest the swap leg still goes through it.
        meta.setRouter(makeAddr("router"));
        factory = new ViFiFactory(meta, MAX_GAMMA);
        meta.setFactory(address(factory));
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev The real mint leg, putting R and F on the core's own balance the way `expansion`
    /// does before its swap. No approval follows it any more: the core settles out of its own
    /// balance, so the allowance the router needed is gone with the router.
    function _mintOntoCore(bytes32 id, uint256 usdcIn) internal {
        address payer = makeAddr("payer");
        fundUSDC(payer, usdcIn);
        vm.startPrank(payer);
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
        vm.stopPrank();
    }

    /// @notice The swap agrees with the constant-product formula read off the pool's own live
    /// reserves, so the leg is pricing against the pool rather than against anything restated.
    /// @dev THE TOLERANCE IS v4's SQRT-PRICE ROUNDING, not slack. `Pool.swap` walks a sqrt price
    /// rather than evaluating `x*y=k` directly, so it lands a small residue short of the naive
    /// formula, consistent with rounding favouring the pool. `1e8` on a ~6.5e22 result is orders
    /// of magnitude above that residue and orders of magnitude below any real defect: a 1-pip
    /// fee alone would miss by 6.5e16, and reading the wrong reserve or the wrong direction
    /// misses by more again.
    function test_swapExactly_deliversTheConstantProductAmount() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 rIn = 1_000e18;
        uint256 xR = c.rt.balanceOf(Addresses.POOL_MANAGER);
        uint256 yF = c.ft.balanceOf(Addresses.POOL_MANAGER);
        uint256 expectedFOut = Math.mulDiv(yF, rIn, xR + rIn);

        // Giving R, taking F: `zeroForOne` names R's side, true exactly when FT is not currency0.
        // forge-lint: disable-next-line(unsafe-typecast) , a fixed 18-dp literal
        (, uint256 fOut) = meta.exposed_swapVpamm(id, !c.ftIsCurrency0, -int256(rIn));

        assertGt(fOut, 0, "the swap actually moved F, not a zero-value no-op");
        assertApproxEqAbs(
            fOut,
            expectedFOut,
            1e8,
            "fOut matches Y_F * rIn / (X_R + rIn) off the live reserves, up to v4's own sqrt-price rounding"
        );
    }

    /// @notice Settlement leaves no residue anywhere, and the core is credited every unit.
    /// @dev THE SECOND ASSERTION IS THE ONE WITH TEETH. A zero balance somewhere is necessary
    /// but not sufficient -- a `_take` paying a wrong third party would also leave zero behind --
    /// so the core's own credit is checked against the swap's return value. Proven to have teeth
    /// by mutation: taking one wei less than the pool credited fails this.
    /// @dev THE CORE IS BOTH PAYER AND PAYEE NOW, which is what the move bought. The router's
    /// version had to assert "nothing left on the router" because the router stood between the
    /// two; here there is no third address for a unit to strand on.
    function test_swapExactly_holdsNothingAtRest() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 rIn = 1_000e18;
        uint256 fBefore = c.ft.balanceOf(address(meta));
        uint256 rBefore = c.rt.balanceOf(address(meta));

        // forge-lint: disable-next-line(unsafe-typecast) , a fixed 18-dp literal
        (uint256 rPaid, uint256 fOut) = meta.exposed_swapVpamm(id, !c.ftIsCurrency0, -int256(rIn));

        assertEq(rPaid, rIn, "the whole offered leg was consumed");
        assertEq(rBefore - c.rt.balanceOf(address(meta)), rIn, "and left the core exactly once");
        assertEq(c.ft.balanceOf(address(meta)) - fBefore, fOut, "the core received every unit the swap returned");
    }

    /// @notice Exact-output delivers exactly `rOut`, not approximately.
    /// @dev THE SPECIFIED LEG IS THE ONE ASSERTED. On an exact-output swap the specified side is
    /// what was `received`, and `swapExactly`'s own `IncompleteFill` is what makes a short fill
    /// a revert rather than a quietly smaller return -- which matters because `contraction`
    /// books its `Delta_U` off this number.
    function test_swapExactly_deliversExactlyTheRequestedR() public {
        bytes32 id = _createNgn();
        _mintOntoCore(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 rOut = 500e18;
        uint256 rBefore = c.rt.balanceOf(address(meta));

        // Giving F, taking R, exact output: `zeroForOne` names F's side.
        // forge-lint: disable-next-line(unsafe-typecast) , a fixed 18-dp literal
        (uint256 fIn, uint256 rGot) = meta.exposed_swapVpamm(id, c.ftIsCurrency0, int256(rOut));

        assertEq(rGot, rOut, "exactly the requested R, not approximately");
        assertEq(c.rt.balanceOf(address(meta)) - rBefore, rOut, "and it landed on the core");
        assertGt(fIn, 0, "the input leg was really spent");
    }

    /// @notice v4's callback is the PoolManager's to make, and nobody else's.
    /// @dev IT MOVED TO THE CORE WITH THE LOCK. `ViFiRouter` keeps its own for the ssAMM; this
    /// asserts the core's, which is new. The guard is the whole defence: v4 calls
    /// `unlockCallback` only on the address that called `unlock`, so a caller that is not the
    /// PoolManager is the only way params this contract did not choose could ever arrive.
    function test_unlockCallback_refusesANonPoolManagerCaller() public {
        vm.prank(makeAddr("outsider"));
        vm.expectRevert(MetaVifi.NotPoolManager.selector);
        meta.unlockCallback("");
    }
}
