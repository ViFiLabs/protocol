// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;
using CoreStateLib for MetaVifiHarness;

/// @notice The airlock's second boundary, canon `core-maths.md` §5.3/§5.4: `H_U <-> XYZ`,
/// the two depth passages **P7** (`addDepth`) and **P8** (`removeDepth`).
/// @dev THEY LAND AS A PAIR ON PURPOSE. P7 alone would let a currency's depth only ever
/// grow, which leaves `S^res_R` -- the reserve that is the whole reason canon bounds a
/// removal -- never once exercised. Before this pair a currency's pool depth was fixed at
/// genesis and NOTHING in the POC could change it; measured, 18x the seed
/// bought ~75x the trade ceiling, so depth is the dominant lever on what the protocol can
/// actually serve.
/// @dev A SEPARATE SUITE FROM `Airlock.t.sol`, DELIBERATELY. That suite pins `navL()` against
/// `NAV_L_BEFORE_THE_SPLIT`, a golden value measured on the PRE-SPLIT build and coupled to
/// its fixture exactly; anything that added a currency to it would silently invalidate the
/// one number that suite rests on. This fixture is its own, and the tests below re-derive
/// every quantity they assert rather than importing one.
/// @dev THE THREE PROPERTIES THE PAIR IS JUDGED ON, all asserted below:
///   1. `navL()` does not move -- a reallocation changes WHERE capital sits, never how much
///      there is. Exact for P8 unconditionally, exact for P7 while `O_R = P_R` (which is
///      where this POC always sits), and directional off it -- see `MetaVifi.addDepth`.
///   2. Everything routes through the parked books `(Z_R, Z_F)`, never pool-direct -- canon
///      `:377`, "the parked books are the only door to the pool".
///   3. Supply moves by the mint/exercise leg AND NOTHING ELSE: the parked<->pool transfer
///      legs are supply-neutral (canon `:608`), so an extra mint or burn hiding inside a
///      relocation shows up as a supply delta that does not match its row.
contract DepthTest is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiLens internal lens;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    address internal rateSource;

    /// @dev A funded caller for `exposed_mint`, which is what parks R here; nothing in this suite
    /// mints through `expansion`.
    address internal router = makeAddr("router");

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    // What `_genesis` leaves in the hub for P7 to spend. It is pushed there by the float
    // leg rather than left by genesis: canon's Definition 10 opens a VFE at `H_U = 0` with
    // the buffer already in `C_U`, and canon's own P6 bullet says "an empty hub is
    // replenished first via the float leg" (`core-maths.md:420`). Numerically unchanged from
    // the buffer this used to read off genesis, so every measured figure below is too.
    uint256 internal constant GENESIS_HUB = 50_000e6;

    // What each passage moves. Deliberately not equal to the hub, so a test that passed by
    // draining the bucket flat would not pass here.
    uint256 internal constant ADD = 10_000e6;
    uint256 internal constant REMOVE_WITHIN_EXIT_CAP = ADD / 2;

    // I_R is 5% of the fixture gate genesis rate.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        lens = _deployLens(meta);
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`.
    function _createCurrency(string memory currencyName, uint256 provision, address src, uint256 premium)
        internal
        returns (bytes32)
    {
        hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: src,
                issuer: issuer,
                provision: provision,
                premium: premium,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _genesis() internal returns (bytes32 id) {
        _fillFloat(GENESIS_FLOAT);
        id = _createCurrency("NGN", PROVISION, rateSource, PREMIUM);
        // The float leg, because genesis no longer leaves anything here to spend: the buffer
        // now completes its journey to `C_U` inside `registerCurrency` (the P6 half of canon's
        // Definition 10 composite), so a hub-funded passage has to be funded.
        meta.pushToHub(id, GENESIS_HUB);
    }

    function test_addDepth_refusesAPriceMovedOutsideTheAllocatorBand() public {
        bytes32 id = _genesis();
        uint160 standing = VpammReads.sqrtPriceX96(meta.currency(id).vpammKey);
        TestSwapper outsider = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(outsider), 20_000e6);
        outsider.expansion(id, 20_000e6, address(outsider));
        uint160 moved = VpammReads.sqrtPriceX96(meta.currency(id).vpammKey);
        assertTrue(moved != standing, "the outsider moved the vpAMM price");

        bytes4 bandSelector = bytes4(keccak256("addDepth(bytes32,uint256,uint160,uint160)"));
        (bool accepted, bytes memory reason) =
            address(keeper).call(abi.encodeWithSelector(bandSelector, id, 1e6, standing, standing));
        assertFalse(accepted, "a stale price band must refuse the depth addition");
        assertEq(bytes4(reason), Errors.Keeper__PoolPriceOutOfBand.selector, "the band guard refused the moved price");

        (accepted,) = address(keeper).call(abi.encodeWithSelector(bandSelector, id, 1e6, moved, moved));
        assertTrue(accepted, "the live price inside the exact band must succeed");
    }

    function test_addDepth_checksBothPriceBandEdges() public {
        bytes32 id = _genesis();
        uint160 price = VpammReads.sqrtPriceX96(meta.currency(id).vpammKey);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Keeper__PoolPriceOutOfBand.selector, price, price + 1, type(uint160).max)
        );
        keeper.addDepth(id, 1e6, price + 1, type(uint160).max);
        vm.expectRevert(abi.encodeWithSelector(Errors.Keeper__PoolPriceOutOfBand.selector, price, 1, price - 1));
        keeper.addDepth(id, 1e6, 1, price - 1);
        assertEq(meta.depthNextAt(), 0, "rejected bands leave the shared depth clock untouched");

        keeper.addDepth(id, 1e6, price, price);
        assertGt(meta.depthNextAt(), block.timestamp);
    }

    function test_addDepth_capsNavAtTheLastRawDollarUnit() public {
        address gate = _gateFor("CAP");
        _mockOracleRate(gate, keccak256("CAP"), 1_000e18);
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createCurrency("CAP", PROVISION, gate, 50e18);
        meta.pushToHub(id, GENESIS_HUB);
        _mockOracleRate(gate, id, 2_000e18);

        uint256 low;
        uint256 high = ADD;
        while (high - low > 1) {
            uint256 middle = (low + high) / 2;
            uint256 snapshot = vm.snapshotState();
            (bool ok, bytes memory data) =
                address(keeper).call(abi.encodeCall(keeper.addDepth, (id, middle, 1, type(uint160).max)));
            vm.revertToState(snapshot);
            if (ok) {
                low = middle;
            } else {
                assertEq(bytes4(data), Errors.Core__DepthNavExceeded.selector);
                high = middle;
            }
        }

        vm.expectPartialRevert(Errors.Core__DepthNavExceeded.selector);
        keeper.addDepth(id, high, 1, type(uint160).max);
        uint256 beforeNav = meta.nav();
        keeper.addDepth(id, low, 1, type(uint160).max);
        uint256 afterNav = meta.nav();
        assertLe(afterNav - beforeNav, beforeNav * 10 / 10_000);
    }

    function test_depthCooldownIsSharedAcrossDirectionsAndCurrencies() public {
        bytes32 first = _genesis();
        _fillFloat(GENESIS_FLOAT);
        address secondGate = _gateFor("NGN2");
        bytes32 second = _createCurrency("NGN2", PROVISION, secondGate, PREMIUM);
        meta.pushToHub(second, 1_000e6);

        keeper.addDepth(first, 1e6, 1, type(uint160).max);
        uint256 nextAt = meta.depthNextAt();
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DepthCooldown.selector, nextAt));
        keeper.removeDepth(first, 1e18);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DepthCooldown.selector, nextAt));
        keeper.addDepth(second, 1e6, 1, type(uint160).max);
        vm.warp(nextAt - 1);
        vm.expectPartialRevert(Errors.Core__DepthCooldown.selector);
        keeper.addDepth(second, 1e6, 1, type(uint160).max);
        vm.warp(nextAt);
        keeper.addDepth(second, 1e6, 1, type(uint160).max);
    }

    function test_addDepth_isBoundedWithLambdaAboveOne() public {
        address gate = _gateFor("SUB");
        _mockOracleRate(gate, keccak256("SUB"), 1_000e18);
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createCurrency("SUB", PROVISION, gate, 50e18);
        meta.pushToHub(id, GENESIS_HUB);
        _mockOracleRate(gate, id, 500e18);
        assertGt(_pR(meta, id), _oR(meta, id));

        uint256 beforeNav = meta.nav();
        keeper.addDepth(id, 100e6, 1, type(uint160).max);
        uint256 afterNav = meta.nav();
        uint256 movement = beforeNav > afterNav ? beforeNav - afterNav : afterNav - beforeNav;
        assertLe(movement, beforeNav * 10 / 10_000);
    }

    /// @dev `S_R` and `S_F`, the two supplies canon's rows move -- read off the tokens
    /// themselves rather than any ledger this contract keeps, so a book that drifted from
    /// the supply it claims to partition cannot agree with them.
    function _supplies(bytes32 id) internal view returns (uint256 sR, uint256 sF) {
        DataTypes.Currency memory c = meta.currency(id);
        sR = c.rt.totalSupply();
        sF = c.ft.totalSupply();
    }

    /// @dev The R the vpAMM actually holds. A balance read is the right instrument HERE
    /// specifically: the question is whether the pool leg moved, not what it is worth.
    function _pooledR(bytes32 id) internal view returns (uint256) {
        return meta.currency(id).rt.balanceOf(Addresses.POOL_MANAGER);
    }

    /// @dev `W_F`, the circulating fiat: what is neither pooled nor held by the core. The
    /// independent form of `residualDepth`'s own `S_F - Y_F - Z_F`, off balances rather than
    /// off the hook's ledger, so the two cannot agree by sharing an error.
    function _circulatingF(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return c.ft.totalSupply() - c.ft.balanceOf(address(meta)) - _vpammFt(meta, id);
    }

    function _fullExitR(bytes32 id) internal view returns (uint256) {
        return ExitMath.optimalR(_circulatingF(id), _pooledR(id), _vpammFt(meta, id), _pR(meta, id));
    }

    function test_removeDepth_refusesCurrencyExitLossPastTwentyFiveBps() public {
        bytes32 id = _genesis();
        _fillFloat(100_000_000e6);
        bytes32 second = _createCurrency("KES", 50_000_000e6, _gateFor("KES"), PREMIUM);
        assertGt(meta.currency(second).ft.totalSupply(), 0, "the second currency contributes to vault NAV");
        TestSwapper holder = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(holder), 60_000e6);
        holder.expansion(id, 60_000e6, address(holder));

        uint256 exitBefore = meta.exposed_fullExitR(id);
        assertEq(exitBefore, _fullExitR(id), "production full-exit math matches independent balances");
        uint256 navBefore = meta.nav();
        uint256 capacity = lens.liquidCapacity(id);
        uint256 snapshot = vm.snapshotState();
        meta.exposed_forcedRemoveDepth(id, capacity * 1e12);
        uint256 exitAfter = meta.exposed_fullExitR(id);
        assertApproxEqAbs(exitAfter, _fullExitR(id), 1, "the post-removal quote uses the same FT claim");
        uint256 navAfter = meta.nav();
        assertGt((exitBefore - exitAfter) * 10_000, exitBefore * 25, "the currency exit loss exceeds 25 bps");
        assertLe(navAfter - navBefore, navBefore * 10 / 10_000, "the whole-vault cap admits the removal");
        vm.revertToState(snapshot);

        vm.expectPartialRevert(Errors.Core__ExitImpactTooHigh.selector);
        keeper.removeDepth(id, capacity * 1e12);
        assertEq(meta.exposed_fullExitR(id), exitBefore, "the refused pull leaves the exit quote unchanged");
        assertEq(meta.depthNextAt(), 0, "the refused pull does not charge the cooldown");
    }

    function test_removeDepth_acceptsLastWholeDollarInsideExitCap() public {
        bytes32 id = _genesis();
        uint256 exitBefore = _fullExitR(id);
        uint256 minimumExit = Math.mulDiv(exitBefore, 9_975, 10_000, Math.Rounding.Ceil);
        uint256 low;
        uint256 high = ADD / 1e6;

        while (high - low > 1) {
            uint256 mid = (low + high) / 2;
            uint256 snapshot = vm.snapshotState();
            meta.exposed_forcedRemoveDepth(id, mid * 1e18);
            uint256 exitAfter = _fullExitR(id);
            vm.revertToState(snapshot);
            if (exitAfter >= minimumExit) low = mid;
            else high = mid;
        }

        assertGt(low, 0, "some pool removal fits the per-currency cap");
        uint256 lastAcceptedSnapshot = vm.snapshotState();
        keeper.removeDepth(id, low * 1e18);
        assertGe(_fullExitR(id), minimumExit, "the accepted boundary retains the required exit value");
        vm.revertToState(lastAcceptedSnapshot);

        vm.expectPartialRevert(Errors.Core__ExitImpactTooHigh.selector);
        keeper.removeDepth(id, high * 1e18);
    }

    function test_removeDepth_roundsTheExitFloorUp() public {
        bytes32 id = _genesis();
        uint256 exitBefore = meta.exposed_fullExitR(id);
        uint256 floorMinimum = Math.mulDiv(exitBefore, 9_975, 10_000, Math.Rounding.Floor);
        uint256 ceilMinimum = Math.mulDiv(exitBefore, 9_975, 10_000, Math.Rounding.Ceil);
        assertEq(ceilMinimum, floorMinimum + 1, "the fixture's exit leaves a remainder at the 25 bps scale");

        // The largest removal, to the wei, whose exit still reaches the floor-rounded minimum.
        uint256 low;
        uint256 high = ADD * 1e12;
        while (high - low > 1) {
            uint256 mid = (low + high) / 2;
            uint256 snapshot = vm.snapshotState();
            meta.exposed_forcedRemoveDepth(id, mid);
            uint256 exitAfter = meta.exposed_fullExitR(id);
            vm.revertToState(snapshot);
            if (exitAfter >= floorMinimum) low = mid;
            else high = mid;
        }

        uint256 snapshotAtLow = vm.snapshotState();
        meta.exposed_forcedRemoveDepth(id, low);
        assertEq(meta.exposed_fullExitR(id), floorMinimum, "the removal lands one wei under the rounded-up minimum");
        vm.revertToState(snapshotAtLow);

        vm.expectPartialRevert(Errors.Core__ExitImpactTooHigh.selector);
        keeper.removeDepth(id, low);
    }

    function test_removeDepth_cooldownLastsSevenDays() public {
        bytes32 id = _genesis();
        // A plain block.timestamp read can go stale after a warp under via-IR, so read the cheatcode.
        uint256 start = vm.getBlockTimestamp();
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
        assertEq(meta.depthNextAt(), start + 7 days, "a depth call opens a seven day cooldown");

        vm.warp(start + 2 days);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DepthCooldown.selector, start + 7 days));
        keeper.addDepth(id, 1e6, 1, type(uint160).max);

        vm.warp(start + 7 days + 1);
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
        assertEq(meta.depthNextAt(), start + 14 days + 1, "the second call restarts the cooldown");
    }

    function test_nav_roundsTheCirculatingExitValueUpToAUsdcUnit() public {
        bytes32 id = _genesis();
        TestSwapper holder = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(holder), 60_000e6);
        holder.expansion(id, 60_000e6, address(holder));

        uint256 exitR = _fullExitR(id);
        assertGt(exitR % 1e12, 0, "the exit quote is not a whole USDC unit");
        DataTypes.Currency memory c = meta.currency(id);
        uint256 assets = (c.sU + c.hU + c.qU) * 1e12;
        uint256 owed = Math.ceilDiv(exitR, 1e12) * 1e12;
        assertGt(assets, owed, "the currency adds to nav");
        assertEq(meta.nav(), meta.aU() * 1e12 + assets - owed, "nav subtracts the exit value rounded up");
    }

    /// @dev Each case deploys and trades a live Base-fork currency; 128 PR cases took 5.84 seconds
    /// and 256 CI cases took 11.77 seconds locally. At that rate the 100,000 cases of the nightly profile
    /// would take over an hour, so nightly runs twice the CI count.
    /// @dev Unoptimized, 1,000 runs took 41.1 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    /// forge-config: pr.fuzz.runs = 128
    /// forge-config: ci.fuzz.runs = 256
    /// forge-config: nightly.fuzz.runs = 512
    function test_fuzz_removeDepth_keepsNavAndCurrencyExitBounds(uint256 expansionSeed, uint256 depthSeed) public {
        bytes32 id = _genesis();
        uint256 expansionAmount = bound(expansionSeed, 1e6, 60_000e6);
        TestSwapper holder = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(holder), expansionAmount);
        holder.expansion(id, expansionAmount, address(holder));

        uint256 capacity = lens.liquidCapacity(id);
        uint256 rOut = bound(depthSeed, 1, capacity * 1e12 / 100);
        uint256 navBefore = meta.nav();
        uint256 exitBefore = _fullExitR(id);
        keeper.removeDepth(id, rOut);
        uint256 navAfter = meta.nav();
        uint256 movement = navAfter > navBefore ? navAfter - navBefore : navBefore - navAfter;

        assertLe(movement, navBefore * 10 / 10_000, "accepted removal stays inside the vault NAV cap");
        assertGe(
            _fullExitR(id),
            Math.mulDiv(exitBefore, 9_975, 10_000, Math.Rounding.Ceil),
            "accepted removal retains the currency's full-exit RT"
        );
    }

    function test_forcedRemoval_fullExitImpactRisesWithRemovedShare() public {
        bytes32 id = _genesis();
        _fillFloat(100_000_000e6);
        TestSwapper holder = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(holder), 60_000e6);
        holder.expansion(id, 60_000e6, address(holder));

        uint256 exitBefore = _fullExitR(id);
        uint256 capacity = lens.liquidCapacity(id);
        uint256 previousImpact;
        uint256[6] memory shares = [uint256(1), 5, 10, 25, 50, 100];
        for (uint256 i = 0; i < shares.length; i++) {
            uint256 snapshot = vm.snapshotState();
            meta.exposed_forcedRemoveDepth(id, (capacity * shares[i] / 100) * 1e12);
            uint256 impact = (exitBefore - _fullExitR(id)) * 10_000 / exitBefore;
            emit log_named_uint("capacity share percent", shares[i]);
            emit log_named_uint("full exit RT impact bps", impact);
            assertGe(impact, previousImpact, "a larger removal cannot improve the full exit");
            previousImpact = impact;
            vm.revertToState(snapshot);
        }
    }

    /// @dev The OTHER ceiling on a removal, and the one that actually binds: the exercise
    /// needs `(Z_R + Delta_R)*P_R` of fiat and is funded by `Z_F + rho*Delta_R`, so
    /// `Delta_R <= (Z_F - Z_R*P_R)/(P_R - rho)`. Derived here, in the test, from quantities
    /// the core merely reports -- `residualDepth`'s docblock proves this is strictly the
    /// smaller of the two for every `W_F > 0` and `test_theParkedFiatCeilingBindsBefore...`
    /// measures it.
    function _parkedFiatCeiling(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 pr = _pR(meta, id);
        return Math.mulDiv(c.zF - Math.mulDiv(c.zR, pr, 1e18), 1e18, pr - _rho(meta, id));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              P7 — the hub deploys into depth               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's P7 row `(+u, +u*lambda, 0, 0, -u | +u(1-lambda), 0)` read straight off
    /// the ledgers: `Delta H_U = -u`, `Delta S_U = +u`, `Delta A_U = 0` -- the float is not
    /// this passage's to spend -- and not one dollar leaves the contract, because a
    /// reallocation that moved custody would be booking a location change as a payment.
    /// @dev THE PARKED BOOKS ARE THE DOOR (canon `:377`). The proof is `zF`: it
    /// ends holding exactly the fiat the mint made minus the slice the pool took, which is a
    /// number only a route THROUGH the parked layer can produce. A pool-direct P7 would have
    /// left `zF` where it found it.
    function test_addDepth_movesTheHubIntoThePoolThroughTheParkedBooks() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 floatBefore = meta.aU();
        uint256 custodied = IERC20(Addresses.USDC).balanceOf(address(meta));
        uint256 pooledBefore = _pooledR(id);
        uint256 mintedF = Math.mulDiv(ADD * 1e12, _oR(meta, id), 1e18);

        (uint256 rPooled, uint256 fPooled) = keeper.addDepth(id, ADD, 1, type(uint160).max);
        DataTypes.Currency memory c = meta.currency(id);

        assertEq(c.hU, before.hU - ADD, "H_U fell by exactly u");
        assertEq(c.sU, before.sU + ADD, "S_U rose by exactly u: E_U-neutral, canon's P7 row");
        assertEq(meta.aU(), floatBefore, "the float is not this passage's to spend");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(meta)), custodied, "no dollar left the contract");

        assertEq(_pooledR(id), pooledBefore + rPooled, "the pool took exactly the slice reported");
        assertEq(c.xR, _pooledR(id), "pushvpAMM: the X_R ledger is the pool's real holding");
        assertEq(c.zR, before.zR + ADD * 1e12 - rPooled, "Z_R carries the mint's R less the slice");
        assertEq(c.zF, before.zF + mintedF - fPooled, "and Z_F the mint's fiat less the slice");
    }

    /// @dev THE PROPERTY THE WHOLE AIRLOCK RESTS ON: a reallocation changes
    /// where capital sits, never how much there is.
    /// @dev IT IS A HARD EQUALITY AND THE CONDITION FOR THAT IS `O_R = P_R`. Writing the
    /// vault's mark as `S_R - V_F(W_F)` (canon's Proposition 1, quoted in Proposition 8's own
    /// proof at `:669`), this call takes `u` out of
    /// `hU`, puts `u` into `S_R` and leaves `W_F` alone, so the only residue is
    /// `W_F*(1/D - 1/D')` -- zero exactly when the mint leaves `P_R` where it found it.
    /// This POC never leaves `O_R = P_R` on its own: genesis opens there, every mint here is
    /// at `O_R`, every burn is `P_R`-neutral. `test_addDepth_movesNavL...` below is the other
    /// side of that same statement, driven off a rate that HAS moved.
    function test_addDepth_doesNotMoveNavL() public {
        bytes32 id = _genesis();
        uint256 nav = meta.navL();
        assertEq(_oR(meta, id), _pR(meta, id), "the POC sits at O_R = P_R, which is why this is exact");

        keeper.addDepth(id, ADD, 1, type(uint160).max);

        emit log_named_uint("navL before P7", nav);
        emit log_named_uint("navL after    ", meta.navL());
        assertEq(meta.navL(), nav, "P7 moved no value: navL is bit-identical");
    }

    /// @dev A move that shifts the price is not a reallocation. `rho` is bit-identical here because the
    /// balanced slice sits exactly on the fixture's reserve ratio; the hook only promises the slice stays within
    /// one rounding step of the ratio, so a ratio that does not divide evenly would move `rho` by that step.
    /// `P_R` is exact for the separate reason that the mint is at `O_R = P_R`.
    function test_addDepth_preservesRhoAndPR() public {
        bytes32 id = _genesis();
        uint256 rhoBefore = _rho(meta, id);
        uint256 prBefore = _pR(meta, id);

        keeper.addDepth(id, ADD, 1, type(uint160).max);

        assertEq(_rho(meta, id), rhoBefore, "the push leg is price-preserving, bit-for-bit");
        assertEq(_pR(meta, id), prBefore, "and the mint leg is at the protocol rate");
    }

    /// @dev CANON `:608` STATED EXACTLY, AND NOT THE OVERSTATEMENT OF IT. P7 is not
    /// supply-neutral -- its Theorem 1 row carries `Delta S_R = +u*lambda` (`:603`) and its
    /// §5.3 bullet carries `Z_F += u*O_R` (`:406`). What moves no supply is the
    /// parked-to-pool TRANSFER leg. So the assertable statement, and the one that catches a
    /// mint or a burn sneaking into a relocation, is that the supply delta across the whole
    /// call is the mint leg's AND NOTHING ELSE.
    function test_addDepth_movesSupplyByTheMintLegAlone() public {
        bytes32 id = _genesis();
        (uint256 sR, uint256 sF) = _supplies(id);
        uint256 oR = _oR(meta, id);

        keeper.addDepth(id, ADD, 1, type(uint160).max);
        (uint256 sR2, uint256 sF2) = _supplies(id);

        assertEq(sR2 - sR, ADD * 1e12, "S_R rose by the mint leg's u*lambda at lambda = 1");
        assertEq(sF2 - sF, Math.mulDiv(ADD * 1e12, oR, 1e18), "S_F rose by the mint leg's u*O_R");
    }

    /// @dev Canon's slice `q = min(u*lambda, u*O_R/rho)` (`:406`) in its fiat-SURPLUS arm,
    /// which at `lambda = 1` is simply `rho <= O_R`: the R leg binds, the whole mint's R
    /// enters the pool, and the fiat the slice did not need stays in `Z_F`. Canon says that
    /// is "one rule, no cases" -- and there is no branch in the source, because
    /// the slice takes the smaller of the two legs by construction.
    /// @dev `Z_R` IS UNTOUCHED, not merely small, and that is the sharper claim: the slice is
    /// sized off THIS MINT's proceeds, so the R a bare mint parked first is still parked.
    /// A P7 that offered the standing books instead would have swept it in.
    function test_addDepth_pushesTheWholeMintWhileTheFiatIsInSurplus() public {
        bytes32 id = _genesis();
        uint256 parked = 1_000e6;
        fundUSDC(address(this), parked);
        IERC20(Addresses.USDC).transfer(address(meta), parked);
        meta.exposed_mint(id, parked);
        uint256 parkedRBefore = meta.currency(id).zR;
        assertGt(parkedRBefore, 0, "not vacuous: a bare mint left R parked");
        assertLe(_rho(meta, id), _oR(meta, id), "the fixture is in the fiat-surplus arm");

        (uint256 rPooled, uint256 fPooled) = keeper.addDepth(id, ADD, 1, type(uint160).max);

        assertEq(rPooled, ADD * 1e12, "the R leg bound: the whole mint's R went in");
        assertLt(fPooled, Math.mulDiv(ADD * 1e12, _oR(meta, id), 1e18), "the fiat leg did not");
        assertEq(meta.currency(id).zR, parkedRBefore, "and the R already parked was not swept in with it");
    }

    /// @dev The other side of `test_addDepth_doesNotMoveNavL`: off `O_R = P_R` the mint
    /// REPRICES, and calling that a defect would be calling canon's funding rule one. A mint
    /// above the protocol rate raises `P_R`, hence `D`, hence shrinks the marked value of the
    /// circulating claim `V_F(W_F)` -- and that difference is exactly what `navL()` gains.
    /// Asserted as an identity, not merely a direction, so this cannot pass on a coincidence.
    function test_addDepth_movesNavLByTheDilutionOfTheCirculatingClaimWhenTheRateHasMoved() public {
        address gate = _gateFor("CTL");
        _mockOracleRate(gate, keccak256("CTL"), 1_000e18);
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createCurrency("CTL", PROVISION, gate, 50e18);
        meta.pushToHub(id, GENESIS_HUB); // the float leg, for `_genesis`'s reason

        _mockOracleRate(gate, id, 2_000e18); // O_R now above P_R: the currency has devalued

        uint256 nav = meta.navL();
        uint256 wF = _circulatingF(id);
        uint256 markedBefore = Math.mulDiv(wF, 1e18, _dMark(meta, id)); // V_F(W_F), WAD
        keeper.addDepth(id, 500e6, 1, type(uint160).max);
        uint256 markedAfter = Math.mulDiv(wF, 1e18, _dMark(meta, id));

        emit log_named_uint("navL rose by       ", meta.navL() - nav);
        emit log_named_uint("V_F(W_F) fell by   ", (markedBefore - markedAfter) / 1e12);

        assertGt(_pR(meta, id), 1_000e18, "the mint above par raised the protocol rate");
        assertGt(meta.navL(), nav, "so the vault gained");
        assertApproxEqAbs(
            meta.navL() - nav, (markedBefore - markedAfter) / 1e12, 1, "by exactly the circulating claim's dilution"
        );
    }

    /// @dev The hub is the bound, and `Core__PullExceedsHub` is reused rather than a near-duplicate
    /// error minted for it: this is a second claim on the one hub ledger, exactly as
    /// `pushToHub` is a third claim on the one float ledger and reuses `Core__DrawExceedsMax`.
    function test_addDepth_refusesMoreThanTheHub() public {
        bytes32 id = _genesis();
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__PullExceedsHub.selector, GENESIS_HUB + 1, GENESIS_HUB));
        keeper.addDepth(id, GENESIS_HUB + 1, 1, type(uint160).max);
    }

    /// @dev Pinned by selector: a bare `expectRevert` would pass on a downstream currency read.
    function test_addDepth_revertsForAnUnappointedCaller() public {
        bytes32 id = _genesis();
        vm.expectRevert(abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, lp, VifiKeeper.addDepth.selector));
        vm.prank(lp);
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
    }

    function test_addDepth_revertsForAnUnknownCurrency() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        keeper.addDepth(id, 1e6, 1, type(uint160).max);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             P8 — depth de-risks back to the hub            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's P8 row `(-r, -r, 0, 0, +r | 0, 0)`: `Delta H_U = +r`, `Delta S_U = -r`,
    /// `Delta A_U = 0`, no dollar moves. The pool gave up exactly the R the exercise burned
    /// less what the parked book had already covered -- the parked layer drains first.
    function test_removeDepth_returnsPoolDepthToTheHub() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 exitBefore = _fullExitR(id);
        uint256 floatBefore = meta.aU();
        uint256 custodied = IERC20(Addresses.USDC).balanceOf(address(meta));
        uint256 pooledBefore = _pooledR(id);

        (uint256 rExercised, uint256 usdcToHub) = keeper.removeDepth(id, REMOVE_WITHIN_EXIT_CAP * 1e12);
        DataTypes.Currency memory c = meta.currency(id);
        uint256 exitAfter = _fullExitR(id);

        assertGt(exitBefore, exitAfter, "the accepted pull reduces the currency's full-exit quote");
        assertGe(exitAfter * 10_000, exitBefore * 9_975, "the accepted pull stays inside 25 bps");
        assertEq(c.hU, before.hU + usdcToHub, "H_U rose by exactly r");
        assertEq(c.sU, before.sU - usdcToHub, "S_U fell by exactly r: E_U-neutral, canon's P8 row");
        assertEq(meta.aU(), floatBefore, "the float is untouched");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(meta)), custodied, "no dollar left the contract");
        assertEq(pooledBefore - _pooledR(id), rExercised - before.zR, "the pool covered only what Z_R could not");
        assertEq(c.zR, 0, "and the parked book was drained first, to the wei");
        assertEq(c.xR, _pooledR(id), "_pullvpAMM: the X_R ledger is the pool's real holding");
    }

    /// @dev THE SAME CONSERVATION PROPERTY, and here it needs no rate condition at all. Canon's E-8 guard
    /// (a) (`:409`): exercising `z` parked R "consumes marks
    /// `V_R(z) + V_F(z P_R) = z*rho/D + z*P_R/D = z` and yields `z` USD", which is why P8 "is
    /// a NAV-neutral reclassification at every step".
    /// @dev THE ONE UNIT OF TOLERANCE IS THE 6dp FLOOR AND IT IS ACCOUNTED FOR, not waved at.
    /// `S_R` falls by the full WAD `r` while `H_U` rises by `r` FLOORED to USDC's 6 dp, so
    /// `navL()` gives up at most the sub-cent remainder -- the same favour-the-protocol dust
    /// `contraction` already books, in the same direction (down).
    function test_removeDepth_doesNotMoveNavL() public {
        bytes32 id = _genesis();
        uint256 nav = meta.navL();

        keeper.removeDepth(id, REMOVE_WITHIN_EXIT_CAP * 1e12);

        emit log_named_uint("navL before P8", nav);
        emit log_named_uint("navL after    ", meta.navL());
        assertLe(meta.navL(), nav, "P8 never invents value");
        assertApproxEqAbs(meta.navL(), nav, 1, "and gives up at most the 6dp floor's remainder");
    }

    /// @dev Both exact here. `rho` because the pulled slice sits exactly on the fixture's reserve ratio; `P_R` by
    /// Proposition 5's argument applied to the exercise --
    /// `(S_F - r*P_R)/(S_R - r) = P_R` -- which is what makes a de-risk something other than
    /// a charge levied on the holders who stayed.
    function test_removeDepth_preservesRhoAndPR() public {
        bytes32 id = _genesis();
        uint256 rhoBefore = _rho(meta, id);
        uint256 prBefore = _pR(meta, id);

        keeper.removeDepth(id, REMOVE_WITHIN_EXIT_CAP * 1e12);

        assertEq(_rho(meta, id), rhoBefore, "the pull leg is price-preserving, bit-for-bit");
        assertEq(_pR(meta, id), prBefore, "and the exercise is rate-neutral");
    }

    /// @dev The mirror of `test_addDepth_movesSupplyByTheMintLegAlone`: the balanced PULL is
    /// supply-neutral, so the whole call's supply delta is the exercise leg's -- `r` of R
    /// against exactly `r*P_R` of fiat, canon's no-naked-burn guard (`:407`) in ledger form.
    /// A burn without its commensurate fiat would raise `P_R` and is, in canon's words, "a
    /// new instrument requiring its own ratification".
    function test_removeDepth_movesSupplyByTheExerciseLegAlone() public {
        bytes32 id = _genesis();
        (uint256 sR, uint256 sF) = _supplies(id);
        uint256 pr = _pR(meta, id);

        (uint256 rExercised,) = keeper.removeDepth(id, REMOVE_WITHIN_EXIT_CAP * 1e12);
        (uint256 sR2, uint256 sF2) = _supplies(id);

        assertEq(sR - sR2, rExercised, "S_R fell by the exercise leg alone");
        assertEq(sF - sF2, Math.mulDiv(rExercised, pr, 1e18), "and S_F by exactly r*P_R");
    }

    /// @dev Canon `:377`/`:407`: the parked layer "sits one step from USD", so out-flows
    /// drain it first BY CONSTRUCTION and the pool last. Driven off a genuinely large `Z_R`,
    /// which only a bare VARQ mint can leave -- `expansion` swaps every minted R straight
    /// into the pool and is parked-book-neutral, which is exactly why `MetaVifiHarness`
    /// exposes the leg. The pool's R balance is untouched to the wei.
    function test_removeDepth_drainsTheParkedBookBeforeThePool() public {
        bytes32 id = _genesis();
        uint256 parked = 4_000e6;
        fundUSDC(address(this), parked);
        IERC20(Addresses.USDC).transfer(address(meta), parked);
        meta.exposed_mint(id, parked);

        uint256 zRBefore = meta.currency(id).zR;
        uint256 pooledBefore = _pooledR(id);
        assertGe(zRBefore, parked * 1e12, "the bare mint parked its whole R leg");

        (uint256 rExercised,) = keeper.removeDepth(id, parked * 1e12);

        assertEq(rExercised, parked * 1e12, "the parked book covered the whole request");
        assertEq(_pooledR(id), pooledBefore, "so the pool leg never ran: X_R is untouched to the wei");
        assertEq(meta.currency(id).zR, zRBefore - parked * 1e12, "Z_R paid for all of it");
    }

    /// @dev THE BOUND THAT IS THE POINT OF P8, canon's Definition 8 (`:379`, bound at `:385`):
    /// `Delta_R <= S^res_R`, i.e. the pool retains at least `Delta^max_R = x(W_F)`, the
    /// redemption depth the ENTIRE circulating supply would consume if it contracted at once.
    /// Mutation-tested: delete the check and this test dies with `Core__ParkedFiatShortfall`
    /// instead, which is a different selector and therefore a failure.
    /// @dev THE BOUND READS ON THE POOL LEG, NOT ON `rOut`, so the request here is the
    /// parked book PLUS one wei past the residual -- parked R is not purchasable, so spending
    /// it cannot degrade what a departing holder can buy (canon `:409`, "the `X_R` re-basing
    /// IS the seniority protection").
    function test_removeDepth_refusesMoreThanTheResidual() public {
        bytes32 id = _genesis();
        uint256 residual = meta.residualDepth(id);
        uint256 zR = meta.currency(id).zR;

        emit log_named_uint("S^res_R", residual);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__RemovalExceedsResidual.selector, residual + 1, residual));
        keeper.removeDepth(id, zR + residual + 1);
    }

    /// @dev The refusal a caller reaching for too much ACTUALLY hits, and the reason the
    /// residual is checked first. The exercise's fiat leg comes out of `Z_F`, and `Z_F` runs
    /// out strictly before `S^res_R` does -- proved from Lemma 3 in `residualDepth`'s
    /// docblock, measured in the test below. Canon's no-naked-burn guard (`:407`) is why this
    /// is a refusal rather than a smaller burn.
    /// @dev PINNED BY SELECTOR WITHOUT ITS ARGUMENTS, through `expectPartialRevert` and not
    /// a bare `expectRevert`: both arguments are functions of what the balanced pull actually
    /// delivered, which is the pool's rounding to decide and not this test's to predict.
    /// `expectPartialRevert` still fails on any other selector, so the guard under test is
    /// named -- `expectRevert(bytes4)` is the WRONG tool here and says so out loud, comparing
    /// four bytes against a 36-byte payload and failing on the error it was asked for.
    function test_removeDepth_refusesWhenTheParkedFiatCannotCoverTheExercise() public {
        bytes32 id = _genesis();
        uint256 residual = meta.residualDepth(id);
        uint256 zR = meta.currency(id).zR;
        assertGt(residual, _parkedFiatCeiling(id), "the request below clears the residual and not the fiat");

        vm.expectPartialRevert(Errors.Core__ParkedFiatShortfall.selector);
        keeper.removeDepth(id, zR + residual);
    }

    /// @dev A REMOVAL AT THE EXACT LIQUID CAPACITY STILL CLEARS THE PARKED-FIAT CHECK. The raise asks
    /// for up to `liquidCapacity` in whole USDC units, and that floor normally leaves parked fiat to
    /// spare; a capacity that is a whole number of units leaves none. So the request here is the
    /// capacity unfloored, rebuilt from `liquidCapacity`'s own terms, and every amount below it.
    /// @dev Killed by: a pull that rounds the fiat it returns below what the exercise burns (the raise
    /// reverts `Core__ParkedFiatShortfall` at its last pull and every escalating mark with it).
    /// @dev Unoptimized, 1,000 runs took 38.4 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    /// forge-config: pr.fuzz.runs = 1000
    /// forge-config: ci.fuzz.runs = 2500
    function test_fuzz_removeDepth_clearsTheParkedFiatCheckAtTheExactCapacity(uint256 parkedSeed, uint256 drawSeed)
        public
    {
        bytes32 id = _genesis();
        uint256 parked = bound(parkedSeed, 0, 20_000e6);
        if (parked != 0) {
            fundUSDC(address(this), parked);
            IERC20(Addresses.USDC).transfer(address(meta), parked);
            meta.exposed_mint(id, parked);
        }

        DataTypes.Currency memory c = meta.currency(id);
        uint256 pr = _pR(meta, id);
        uint256 poolRate = _rho(meta, id);
        uint256 zStar = Math.min(c.zR, Math.mulDiv(c.zF, 1e18, pr));
        uint256 rStar = meta.residualDepth(id);
        if (pr > poolRate) {
            uint256 budget = c.zF - Math.mulDiv(zStar, pr, 1e18);
            rStar = Math.min(rStar, Math.mulDiv(budget, 1e18, pr - poolRate));
        }
        uint256 exactCapacity = zStar + rStar; // redemption tokens, WAD
        assertEq(exactCapacity / 1e12, lens.liquidCapacity(id), "the same capacity the lens publishes");
        vm.assume(exactCapacity != 0);

        // Half the runs take the edge itself, the rest any amount below it.
        uint256 rOut = drawSeed % 2 == 0 ? exactCapacity : bound(drawSeed, 1, exactCapacity);
        // The raise's uncapped removal: the keeper's door limits what one call moves.
        (uint256 rExercised,) = meta.exposed_forcedRemoveDepth(id, rOut);
        assertLe(rExercised, rOut, "never exercises more than asked");
    }

    /// @notice The fiat-location P step: both depth passages write `zF`, so each refuses
    /// to finish while the core holds less fiat than `Z_F` books.
    /// @dev Production change this catches: either passage writing `zF` without running the
    /// shared P step, or the fiat clause leaving it.
    function test_addDepth_revertsWhenTheCoreHoldsLessFiatThanZF() public {
        bytes32 id = _genesis();
        _leakOneUnitPastZF(id);

        vm.expectPartialRevert(Errors.Core__FLocationInvariantViolated.selector);
        keeper.addDepth(id, ADD, 1, type(uint160).max);
    }

    function test_removeDepth_revertsWhenTheCoreHoldsLessFiatThanZF() public {
        bytes32 id = _genesis();
        _leakOneUnitPastZF(id);

        vm.expectPartialRevert(Errors.Core__FLocationInvariantViolated.selector);
        keeper.removeDepth(id, ADD * 1e12);
    }

    /// @dev Seeds the booking bug: moves out every unit of fiat the core holds above `zF`, plus
    /// one, so the book claims exactly one unit more than custody holds.
    function _leakOneUnitPastZF(bytes32 id) internal {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 surplus = c.ft.balanceOf(address(meta)) - c.zF;
        vm.prank(address(meta));
        c.ft.transfer(makeAddr("sink"), surplus + 1);
    }

    function test_removeDepth_revertsForAnUnappointedCaller() public {
        bytes32 id = _genesis();
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, lp, MetaVifi.removeDepth.selector)
        );
        vm.prank(lp);
        keeper.removeDepth(id, 1e18);
    }

    function test_removeDepth_revertsForAnUnknownCurrency() public {
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        keeper.removeDepth(id, 1e18);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*        The reserve, and which ceiling actually binds        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's Slippage Wall (Proposition 6, `:399`) and the Lemma 3 inequality under
    /// it (`:389`): `x(W_F) < V_F(W_F) = W_F/D`. Draining the whole circulating supply
    /// realizes strictly less than its marked claim, so the reserve the pool keeps back is
    /// real depth rather than an accounting figure. Checked against `residualDepth`'s own
    /// output, so a residual computed off the wrong quantity fails here.
    function test_residualDepth_obeysTheSlippageWall() public {
        bytes32 id = _genesis();
        uint256 residual = meta.residualDepth(id);
        (uint256 xR,) = _poolLegs(id);
        uint256 deltaMaxR = xR - residual; // Delta^max_R = X_R - S^res_R
        uint256 markedClaim = Math.mulDiv(_circulatingF(id), 1e18, _dMark(meta, id)); // V_F(W_F)

        emit log_named_uint("Delta^max_R = x(W_F)", deltaMaxR);
        emit log_named_uint("V_F(W_F)            ", markedClaim);

        assertGt(deltaMaxR, 0, "a live currency reserves real depth");
        assertLt(deltaMaxR, markedClaim, "and less than the claim's mark: the Slippage Wall");
        assertLt(residual, xR, "the residual is strictly inside the pool reserve");
    }

    /// @dev CANON `:409` CALLS THIS RE-BASING "THE SENIORITY PROTECTION" ITSELF, so it gets
    /// its own test rather than riding on the others: Definition 8 reads on `X_R`, the POOL
    /// reserve, and NOT on `S_R = X_R + Z_R`. "Had `S^res_R` stayed on `S_R`, the bound would
    /// have inflated by exactly `Z_R` and let removals drain below the service reserve" --
    /// users can buy R only from the pool, so parked R is not depth.
    /// @dev DRIVEN OFF A BARE VARQ MINT, which moves `Z_R` and nothing else the reserve reads:
    /// `X_R`, `Y_F` and `W_F` are untouched and the mint is at `O_R = P_R`, so a correct
    /// residual is BIT-IDENTICAL afterwards while an `S_R`-based one jumps by the whole mint.
    /// @dev CANON'S DEFINITION 8 (`core-maths.md:379`) RE-DERIVED IN THE TEST, off inputs the
    /// core did not hand it: `S^res_R = X_R - x(W_F)`, with the pool legs read off BALANCES
    /// (`_poolLegs`) and `W_F` off balances too (`_circulatingF`), where `CoreLib.residualDepth`
    /// reads the legs off the hook's ledger and `W_F` off the `S_F - Y_F - Z_F` identity.
    /// Only the root itself is shared, which is deliberate -- `ExitMath.optimalR` has its own
    /// differential suite against mpmath, and re-implementing Newton here would test this file's
    /// arithmetic rather than the contract's.
    /// @dev IT EXISTS BECAUSE THE OTHER TWO RESIDUAL TESTS CANNOT SEE A WRONG BOUND.
    /// `test_removeDepth_refusesMoreThanTheResidual` compares the ENFORCED bound against the
    /// PUBLISHED one, and since M10 collapsed the two to one source (`CoreLib.residualDepth`)
    /// they agree by construction: mutate the body to `return xR` and that test still passes,
    /// because both of its sides move together. Measured -- before this test, the whole suite
    /// caught that mutation in exactly ONE place, and that place was in `Realization.t.sol`,
    /// reaching it through `liquidCapacity`. A bound this senior should not depend on a
    /// neighbouring suite noticing.
    function test_residualDepth_isCanonsRemovalBoundOffIndependentlyReadReserves() public {
        bytes32 id = _genesis();
        (uint256 xR, uint256 yF) = _poolLegs(id);
        uint256 deltaMaxR = ExitMath.optimalR(_circulatingF(id), xR, yF, _pR(meta, id));

        emit log_named_uint("X_R (pool balance)          ", xR);
        emit log_named_uint("Delta^max_R = x(W_F)        ", deltaMaxR);

        assertGt(deltaMaxR, 0, "the senior reserve is real: the whole circulating W_F buys depth");
        assertLt(deltaMaxR, xR, "and the pool holds more than it, so a removal has room");
        // `_poolLegs` reads the pool's R off a BALANCE and the core reads it off the hook's ledger, which
        // are the same number, so the bound is exact. The mutation this test exists to catch (`return xR`,
        // dropping the subtraction) moves the answer by 9.9e21.
        assertEq(meta.residualDepth(id), xR - deltaMaxR, "S^res_R is X_R less the senior reserve");
    }

    function test_residualDepth_readsOnThePoolReserveAndNotOnTheSupply() public {
        bytes32 id = _genesis();
        uint256 residualBefore = meta.residualDepth(id);
        uint256 zRBefore = meta.currency(id).zR;
        uint256 pooledBefore = _pooledR(id);

        uint256 parked = 4_000e6;
        fundUSDC(address(this), parked);
        IERC20(Addresses.USDC).transfer(address(meta), parked);
        meta.exposed_mint(id, parked);

        assertEq(meta.currency(id).zR - zRBefore, parked * 1e12, "the bare mint parked R and pooled none");
        assertEq(_pooledR(id), pooledBefore, "X_R did not move");
        assertEq(meta.residualDepth(id), residualBefore, "so the reserve did not either: it reads on X_R, not S_R");
    }

    /// @dev Canon's EMPTY-SLICE BOUNDARY (`:406`): "the balanced push is zero and the entire
    /// mint stays parked; P7 does not revert and never opens a pool". A P7 that cannot afford
    /// a unit of liquidity is a no-op, not a failure.
    function test_addDepth_ofNothingIsANoOp() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 nav = meta.navL();
        uint256 pooledBefore = _pooledR(id);

        (uint256 rPooled, uint256 fPooled) = keeper.addDepth(id, 0, 1, type(uint160).max);

        assertEq(rPooled, 0, "nothing was pushed");
        assertEq(fPooled, 0, "on either leg");
        assertEq(_pooledR(id), pooledBefore, "the pool is untouched");
        assertEq(meta.currency(id).hU, before.hU, "the hub is untouched");
        assertEq(meta.navL(), nav, "and navL is untouched");
    }

    /// @dev A MEASURED FINDING. `S^res_R` reads as "the whole
    /// point of P8", and it is the SENIOR bound -- but it can never be the BINDING one while
    /// the exercise sources its fiat from `Z_F`. The two ceilings differ by
    /// `[(P_R - rho)*x(W_F) - W_F]/(P_R - rho)`, independent of `Z_R`, and Lemma 3 makes that
    /// strictly negative for every `W_F > 0`; they coincide only at `W_F = 0`, which is
    /// canon's own "P8 drains `X_R` flat" boundary (`:406`). Full derivation in
    /// `residualDepth`'s docblock. The consequence for the source is the ORDER of
    /// the two checks: the senior claim is named first, so a caller reaching past the reserve
    /// is told it is the reserve.
    function test_theParkedFiatCeilingBindsBeforeTheResidual() public {
        bytes32 id = _genesis();

        emit log_named_uint("S^res_R (the senior bound)     ", meta.residualDepth(id));
        emit log_named_uint("parked-fiat ceiling (the binding one)", _parkedFiatCeiling(id));

        assertLt(_parkedFiatCeiling(id), meta.residualDepth(id), "the fiat runs out first, always");

        // And it stays true after a P7 doubles the pool: both ceilings move with the
        // construction, the gap does not close.
        keeper.addDepth(id, ADD, 1, type(uint160).max);
        assertLt(_parkedFiatCeiling(id), meta.residualDepth(id), "and after the depth grew");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The round trip                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev P7 then P8 for the same quantity puts every bucket back where it started, within
    /// the rounding each leg is documented to keep: the pool's fiat leg floors on a removal,
    /// and the dollar leg floors to 6 dp (one raw USDC unit). Both residues favour the
    /// protocol, and `navL()` moves DOWN by one unit at most -- never up, which is the
    /// direction that would mean a round trip could mint vault equity out of nothing.
    function test_addDepth_thenRemoveDepth_returnsToTheStart() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 nav = meta.navL();
        uint256 rhoBefore = _rho(meta, id);
        uint256 pooledBefore = _pooledR(id);
        (uint256 sR, uint256 sF) = _supplies(id);

        (uint256 rPooled,) = keeper.addDepth(id, ADD, 1, type(uint160).max);
        vm.warp(block.timestamp + 7 days);
        keeper.removeDepth(id, rPooled);

        DataTypes.Currency memory c = meta.currency(id);
        (uint256 sR2, uint256 sF2) = _supplies(id);

        assertEq(_rho(meta, id), rhoBefore, "rho is untouched by either leg");
        assertApproxEqAbs(c.hU, before.hU, 1, "the hub is back, less the 6dp floor");
        assertApproxEqAbs(c.sU, before.sU, 1, "as is the escrow");
        assertApproxEqAbs(_pooledR(id), pooledBefore, 1e6, "and the pool's depth");
        assertApproxEqAbs(sR2, sR, 1e6, "S_R came back: the mint and the exercise cancelled");
        assertApproxEqAbs(sF2, sF, 1e18, "and so did S_F");
        assertLe(meta.navL(), nav, "a round trip cannot mint vault equity");
        assertApproxEqAbs(meta.navL(), nav, 1, "and gives up at most one unit of dust");
    }

    /// @dev The pool's `(X_R, Y_F)` off the PoolManager's balances (the FT net of the ssAMM's claims), which
    /// agree with what `residualDepth` reads off the hook's ledger.
    function _poolLegs(bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(id);
        yF = _vpammFt(meta, id);
        xR = c.rt.balanceOf(Addresses.POOL_MANAGER);
    }
}
