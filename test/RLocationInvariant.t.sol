// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";

import {DataTypes} from "src/utils/DataTypes.sol";

import {Test} from "@forge-std/Test.sol";

import {ForkFixture} from "./ForkFixture.sol";

import {Addresses} from "script/helpers/Addresses.sol";

import {MetaVifiHarness} from "./MetaVifiHarness.sol";

import {ViFiFactory} from "src/ViFiFactory.sol";

import {VifiKeeper} from "src/VifiKeeper.sol";

import {TestSwapper} from "./TestSwapper.sol";

import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Errors} from "src/utils/Errors.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;
using CoreStateLib for MetaVifiHarness;

/// @notice Drives the five R-moving bodies against one live currency in whatever order the
/// invariant engine picks: `expansion`, `contraction`, the bare mint into the parked books,
/// `addDepth` behind a hub push, and `removeDepth`. Every action is a `try`, because a sequence
/// the engine invents can land on a state a body refuses by name (a hub too small to deploy, a
/// depth the residual will not release), and a refusal is not what this suite measures.
/// @dev `terminate` is left out on purpose. It ends the entry, so every later call in the
/// sequence would refuse `Core__CurrencyTerminated` and the engine's depth would buy nothing;
/// `Termination.t.sol` checks the ledger after it.
contract RLocationHandler is Test {
    using PoolIdLibrary for PoolKey;

    MetaVifiHarness public meta;
    VifiKeeper public keeper;
    TestSwapper public router;
    bytes32 public id;
    address public governor;
    address public holder;

    /// @dev One draw in this many is below one USDC, down to a single raw unit
    uint256 internal constant DUST_ONE_IN = 4;
    uint256 internal constant DUST_USDC = 1e6 - 1;
    uint256 internal constant DUST_SHIFT = 128;

    /// @dev Set when any action reverted with the P step's own error. A writer that forgets `xR`
    /// fails its body's P step rather than the balance invariant below, and a bare `try` would
    /// swallow that, so the refusal is screened instead of discarded.
    bool public ghost_pStepFailed;

    /// @dev Set if a swap (an `expansion` or a `contraction`) left the vpAMM's reserve product below what it was
    bool public ghost_kFell;

    /// @dev Set if a deposit or a withdrawal moved the reserves off the pool's price by a whole rounding step or more
    bool public ghost_sliceOffPrice;

    /// @dev Calls that landed, per action, so a run that refused everything is visible.
    mapping(bytes4 => uint256) public ghost_landed;

    constructor(
        MetaVifiHarness meta_,
        VifiKeeper keeper_,
        TestSwapper router_,
        bytes32 id_,
        address governor_,
        address holder_
    ) {
        meta = meta_;
        keeper = keeper_;
        router = router_;
        id = id_;
        governor = governor_;
        holder = holder_;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Actions                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev P1 through the router: R minted and swapped into the pool by `VARQLib.swapRForF`.
    function expansion(uint256 usdcSeed) external {
        uint256 usdcIn = (usdcSeed >> DUST_SHIFT) % DUST_ONE_IN == 1
            ? bound(usdcSeed, 1, DUST_USDC)
            : bound(usdcSeed, 1e6, 20_000e6);
        deal(Addresses.USDC, address(router), usdcIn, true);
        (uint256 r0, uint256 r1,,) = _reads();
        try router.expansion(id, usdcIn, holder) {
            ghost_landed[this.expansion.selector]++;
            _checkProductHeld(r0, r1);
        } catch (bytes memory reason) {
            _screen(reason);
        }
    }

    /// @dev P2 through the router: R bought back out of the pool by `VARQLib._settleR`. A refused
    /// exit leaves the fiat on the router, so it is handed back rather than lost to later calls.
    function contraction(uint256 fiatSeed) external {
        IERC20 ft = IERC20(address(meta.currency(id).ft));
        uint256 held = ft.balanceOf(holder);
        if (held < 2) return;
        uint256 exitF = bound(fiatSeed, held / 20 + 1, held / 2);
        vm.prank(holder);
        ft.transfer(address(router), exitF);
        (uint256 r0, uint256 r1,,) = _reads();
        try router.contraction(id, exitF, holder) {
            ghost_landed[this.contraction.selector]++;
            _checkProductHeld(r0, r1);
        } catch (bytes memory reason) {
            _screen(reason);
            vm.prank(address(router));
            ft.transfer(holder, exitF);
        }
    }

    /// @dev The bare VARQ mint: R into the parked book, none into the pool, so `X_R` must not move.
    function mint(uint256 usdcSeed) external {
        uint256 usdcIn = bound(usdcSeed, 1e6, 10_000e6);
        deal(Addresses.USDC, address(this), usdcIn, true);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        try meta.exposed_mint(id, usdcIn) {
            ghost_landed[this.mint.selector]++;
        } catch (bytes memory reason) {
            _screen(reason);
        }
    }

    /// @dev P7 behind the float leg that funds it: R pushed into the pool by `AirlockLib.pushvpAMM`.
    function addDepth(uint256 usdcSeed) external {
        uint256 usdc = bound(usdcSeed, 1e6, 5_000e6);
        vm.prank(governor);
        try meta.pushToHub(id, usdc) {} catch {}
        uint256 hub = meta.currency(id).hU;
        if (hub == 0) return;
        // A depth call opens a cooldown on every currency, so each depth call first waits it out.
        vm.warp(Math.max(vm.getBlockTimestamp(), meta.depthNextAt()));
        (uint256 r0, uint256 r1, uint256 p0, uint256 p1) = _reads();
        vm.prank(governor);
        try keeper.addDepth(id, hub < usdc ? hub : usdc, 1, type(uint160).max) {
            ghost_landed[this.addDepth.selector]++;
            _checkSliceOnPrice(r0, r1, p0, p1);
        } catch (bytes memory reason) {
            _screen(reason);
        }
    }

    /// @dev P8: R pulled out of the pool by `AirlockLib._pullvpAMM`.
    function removeDepth(uint256 rSeed) external {
        uint256 xR = meta.currency(id).xR;
        if (xR < 1e18) return;
        uint256 rOut = bound(rSeed, 1e18, xR / 10);
        vm.warp(Math.max(vm.getBlockTimestamp(), meta.depthNextAt()));
        (uint256 r0, uint256 r1,,) = _reads();
        vm.prank(governor);
        try keeper.removeDepth(id, rOut) {
            ghost_landed[this.removeDepth.selector]++;
            _checkSliceOnPrice(r0, r1, r0, r1);
        } catch (bytes memory reason) {
            _screen(reason);
        }
    }

    /// @dev The vpAMM's live reserves and the pair its price is read from, both in key order
    function _reads() internal view returns (uint256 r0, uint256 r1, uint256 p0, uint256 p1) {
        PoolKey memory key = meta.currency(id).vpammKey;
        IvpAMMHook hook = IvpAMMHook(address(key.hooks));
        (r0, r1) = hook.reserves(key.toId());
        (p0, p1) = hook.priceReserves(key.toId());
    }

    function _checkProductHeld(uint256 r0Before, uint256 r1Before) internal {
        (uint256 r0, uint256 r1,,) = _reads();
        if (r0 * r1 < r0Before * r1Before) ghost_kFell = true;
    }

    /// @dev A deposit or a withdrawal changes each reserve by a slice, and the two slices may differ from the
    /// pool's ratio by less than the larger of the two reserves it is priced on
    function _checkSliceOnPrice(uint256 r0Before, uint256 r1Before, uint256 p0, uint256 p1) internal {
        (uint256 r0, uint256 r1,,) = _reads();
        uint256 d0 = r0 > r0Before ? r0 - r0Before : r0Before - r0;
        uint256 d1 = r1 > r1Before ? r1 - r1Before : r1Before - r1;
        uint256 a = d0 * p1;
        uint256 b = d1 * p0;
        uint256 skew = a > b ? a - b : b - a;
        if (skew >= (p0 > p1 ? p0 : p1)) ghost_sliceOffPrice = true;
    }

    /// @dev Flags a revert that carries `Core__RLocationInvariantViolated` anywhere in its data. The
    /// router's bodies run inside `VARQHook`, which wraps the core's revert in v4's `WrappedError`,
    /// so the selector is searched for rather than read off the first word.
    function _screen(bytes memory reason) internal {
        bytes4 sel = Errors.Core__RLocationInvariantViolated.selector;
        for (uint256 i = 0; i + 4 <= reason.length; i++) {
            if (
                bytes4(reason[i]) == sel[0] && reason[i + 1] == sel[1] && reason[i + 2] == sel[2]
                    && reason[i + 3] == sel[3]
            ) {
                ghost_pStepFailed = true;
                return;
            }
        }
    }
}

/// @notice The `X_R` ledger against the pool's real holding, across any sequence of the five
/// R-moving bodies. The P step inside each body asserts `S_R = X_R + Z_R` over the core's
/// own ledgers, which cannot see a writer that forgets the ledger and the parked book alike;
/// `rt.balanceOf(poolManager)` can, because the core is the only address that moves RT across the pool
/// boundary; a protocol fee on the pool would not change that, since the hook's swaps accrue none. A body added later that moves R without
/// writing `xR` fails this suite rather than shipping.
contract RLocationInvariantTest is ForkFixture {
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant GENESIS_FLOAT = 400_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    MetaVifiHarness internal meta;
    RLocationHandler internal handler;
    bytes32 internal id;

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        meta.listAdapter(
            address(new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC)),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor("NGN", rateSource),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );

        TestSwapper router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        handler = new RLocationHandler(meta, keeper, router, id, address(this), makeAddr("holder"));

        // One fixed sender: a random one per call is an uncached archive read each time on
        // the fork. See ssAMMInvariantTest.setUp.
        targetSender(makeAddr("invariantSender"));
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](5);
        selectors[0] = RLocationHandler.expansion.selector;
        selectors[1] = RLocationHandler.contraction.selector;
        selectors[2] = RLocationHandler.mint.selector;
        selectors[3] = RLocationHandler.addDepth.selector;
        selectors[4] = RLocationHandler.removeDepth.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @dev Logs what each action landed across the run, so a suite that silently stopped
    /// reaching a body is visible in `-vv` output rather than passing vacuously.
    function afterInvariant() public {
        emit log_named_uint("expansion landed", handler.ghost_landed(RLocationHandler.expansion.selector));
        emit log_named_uint("contraction landed", handler.ghost_landed(RLocationHandler.contraction.selector));
        emit log_named_uint("mint landed", handler.ghost_landed(RLocationHandler.mint.selector));
        emit log_named_uint("addDepth landed", handler.ghost_landed(RLocationHandler.addDepth.selector));
        emit log_named_uint("removeDepth landed", handler.ghost_landed(RLocationHandler.removeDepth.selector));
    }

    /// @notice Each of the five bodies lands once from the live currency, so a body that always refuses fails here
    /// and the campaign never depends on the seed to reach it
    function test_handler_everyActionLands() public {
        handler.expansion(10_000e6);
        handler.contraction(type(uint128).max);
        handler.mint(5_000e6);
        handler.addDepth(1_000e6);
        handler.removeDepth(type(uint128).max);
        assertEq(handler.ghost_landed(RLocationHandler.expansion.selector), 1, "the expansion landed");
        assertEq(handler.ghost_landed(RLocationHandler.contraction.selector), 1, "the contraction landed");
        assertEq(handler.ghost_landed(RLocationHandler.mint.selector), 1, "the mint landed");
        assertEq(handler.ghost_landed(RLocationHandler.addDepth.selector), 1, "the depth add landed");
        assertEq(handler.ghost_landed(RLocationHandler.removeDepth.selector), 1, "the depth removal landed");
        assertFalse(handler.ghost_pStepFailed(), "a body reverted Core__RLocationInvariantViolated");
        assertFalse(handler.ghost_kFell(), "a swap lowered the reserve product");
        assertFalse(handler.ghost_sliceOffPrice(), "a slice moved the reserves off the pool's price");
    }

    /// @notice The ledger is the pool's real holding, to the wei, after every call.
    function invariant_xRLedgerIsThePoolsHolding() public view {
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.xR, c.rt.balanceOf(Addresses.POOL_MANAGER), "X_R ledger == the RT the PoolManager holds");
    }

    /// @notice No body refused on its own P step. This is where a writer that forgets `xR`
    /// alone shows up: its P step reverts, and the handler's `try` would otherwise hide it.
    function invariant_noBodyFailedItsPStep() public view {
        assertFalse(handler.ghost_pStepFailed(), "a body reverted Core__RLocationInvariantViolated");
    }

    /// @notice The vpAMM's ledger is the core's `X_R` on the redemption side, the hook's ERC-6909 claims cover each
    /// leg, both legs are nonzero together, and the pool always has a price to read.
    function invariant_hookLedgerIsXRAndClaimsCoverIt() public view {
        assertEq(
            VpammReads.ledgerFailure(meta.currency(id), IPoolManager(Addresses.POOL_MANAGER)), "", "the vpAMM ledger"
        );
    }

    /// @notice A swap never lowers the reserve product, and a deposit or withdrawal stays on the pool's price.
    function invariant_swapsKeepTheProductAndSlicesStayOnPrice() public view {
        assertFalse(handler.ghost_kFell(), "a swap lowered the reserve product");
        assertFalse(handler.ghost_sliceOffPrice(), "a slice moved the reserves off the pool's price");
    }

    /// @notice The parked book is the core's real holding, so the two ledgers between them place
    /// every unit of `S_R`.
    function invariant_zRIsTheCoresHolding() public view {
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.zR, c.rt.balanceOf(address(meta)), "Z_R == the RT the core holds");
        assertEq(c.rt.totalSupply(), c.xR + c.zR, "S_R = X_R + Z_R");
    }
}
