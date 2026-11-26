// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @notice One actor, two cores. Every action runs on both: the desk-on core, where the Allocator posts door
/// prices, and a desk-off core in the same state. The ghosts keep the actor's result on each core, valued at the
/// start price, and the allowance the design accepts for the desk-on one
contract OtcDeskHandler is Test {
    using PoolIdLibrary for PoolKey;

    struct World {
        MetaVifi core;
        TestSwapper router;
        bytes32 id;
    }

    World[2] internal w; // 0 desk on, 1 desk off
    address internal immutable i_rateSource;
    uint256 internal immutable i_s0;
    uint256 internal immutable i_oR0;
    uint256 internal immutable i_gamma;
    uint256 internal constant START_USDC = 10_000_000e6;
    uint256 internal constant TAU_BPS = 10;
    uint256 internal constant DECAY = 7 days;

    /// @dev The actor's cumulative purchases, and the allowance the design accepts above the no-profit line
    uint256 internal bought;
    uint256 internal lastTime;
    uint256 public allowance; // USDC 6 dp
    uint256 public ops;
    bool public fillOffTheVaultsSide;
    bool public fillChangedSupply;
    uint256 public fills;
    uint256 public forwardFills;
    uint256 public reverseFills;

    constructor(World memory on, World memory off, address rateSource, uint256 gamma) {
        w[0] = on;
        w[1] = off;
        i_rateSource = rateSource;
        i_gamma = gamma;
        i_s0 = _street(0);
        i_oR0 = on.core.currency(on.id).rateSource.rate(on.id);
        lastTime = vm.getBlockTimestamp();
        for (uint256 i = 0; i < 2; i++) {
            deal(Addresses.USDC, address(w[i].router), START_USDC, true);
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Reads                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _pR(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].core.currency(w[i].id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    function _rho(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].core.currency(w[i].id);
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(w[i].core.poolManager(), c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, 1 << 96);
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    function _street(uint256 i) internal view returns (uint256) {
        return _pR(i) + _rho(i);
    }

    function _mintPrice(uint256 i) internal view returns (uint256) {
        DataTypes.Currency memory c = w[i].core.currency(w[i].id);
        uint256 rate = c.rateSource.rate(w[i].id);
        uint256 fr = Math.mulDiv(_pR(i), 1e18, rate);
        return rate + Math.mulDiv(fr, _rho(i), 1e18);
    }

    function _fiat(uint256 i) internal view returns (uint256) {
        return w[i].core.currency(w[i].id).ft.balanceOf(address(w[i].router));
    }

    function _usdc(uint256 i) internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(w[i].router));
    }

    /// @dev The actor's result on world i at the start price, USDC 6 dp
    function result(uint256 i) public view returns (int256) {
        return int256(_usdc(i)) - int256(START_USDC) + int256(Math.mulDiv(_fiat(i), 1e6, i_s0));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Accounting                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Time that passes with a position open adds to what the desk-on core may owe: the held-push bound,
    /// `(inventory + push) x gamma x hold / T`, with the inventory at the start price and the push the actor's
    /// cumulative purchases
    function _accrue() internal {
        uint256 nowT = vm.getBlockTimestamp();
        uint256 dt = nowT - lastTime;
        lastTime = nowT;
        if (dt == 0) return;
        uint256 exposure = Math.mulDiv(_fiat(0), 1e6, i_s0) + bought;
        allowance += Math.mulDiv(exposure, i_gamma * dt, 1e18 * DECAY);
    }

    /// @dev Reads the fills one call made on world i and checks that each is on the vault's side and within a band
    /// of the price read before the call, and that a call the desk filled whole left the supply alone
    function _check(uint256 i, uint256 sPre, uint256 mpPre, uint256 supplyBefore, uint256 requested) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 topic = keccak256("OtcFilled(bytes32,bool,address,uint256,uint256,uint256,uint256,uint256)");
        uint256 filledTotal;
        for (uint256 k = 0; k < logs.length; k++) {
            if (logs[k].emitter != address(w[i].core) || logs[k].topics.length == 0 || logs[k].topics[0] != topic) {
                continue;
            }
            bool forward = uint256(logs[k].topics[2]) != 0;
            (uint256 fmr, uint256 amountIn, uint256 filled,,) =
                abi.decode(logs[k].data, (uint256, uint256, uint256, uint256, uint256));
            fills++;
            filledTotal += filled;
            requested = requested == 0 ? amountIn : requested;
            uint256 low = mpPre < sPre ? mpPre : sPre;
            if (forward) forwardFills++;
            else reverseFills++;
            if (forward) {
                // at or below the mint price, and within a band of the lower of the two prices
                if (fmr > mpPre || fmr * (10_000 + TAU_BPS) < low * 10_000) fillOffTheVaultsSide = true;
                if (i == 0 && fmr > i_s0) allowance += Math.mulDiv(filled, fmr - i_s0, i_s0);
            } else {
                // at or above the street price, and within a band of it
                if (fmr < sPre || fmr * (10_000 - TAU_BPS) > sPre * 10_000) fillOffTheVaultsSide = true;
            }
            if (filled == amountIn && w[i].core.currency(w[i].id).ft.totalSupply() != supplyBefore) {
                fillChangedSupply = true;
            }
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Handlers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Buys fiat with USDC on both cores, exact-in or exact-out
    function buy(uint256 seed, bool exactOut) external {
        _accrue();
        ops++;
        uint256 usd = bound(seed, 1e6, 3_000e6);
        for (uint256 i = 0; i < 2; i++) {
            uint256 sPre = _street(i);
            uint256 mpPre = _mintPrice(i);
            uint256 supply = w[i].core.currency(w[i].id).ft.totalSupply();
            vm.recordLogs();
            if (exactOut) {
                try w[i].router.expand(w[i].id, int256(Math.mulDiv(usd, sPre, 1e6)), address(w[i].router)) {} catch {}
            } else {
                try w[i].router.expansion(w[i].id, usd, address(w[i].router)) {} catch {}
            }
            _check(i, sPre, mpPre, supply, 0);
        }
        bought += usd;
    }

    /// @dev Sells a share of the fiat the actor holds on each core, exact-in or exact-out
    function sell(uint256 seed, bool exactOut) external {
        _accrue();
        ops++;
        uint256 pct = bound(seed, 1, 100);
        for (uint256 i = 0; i < 2; i++) {
            uint256 fiat = Math.mulDiv(_fiat(i), pct, 100);
            if (fiat == 0) continue;
            uint256 sPre = _street(i);
            uint256 mpPre = _mintPrice(i);
            uint256 supply = w[i].core.currency(w[i].id).ft.totalSupply();
            vm.recordLogs();
            if (exactOut) {
                // a USDC target worth about half the fiat, so the exit does not run past the actor's balance
                uint256 target = Math.mulDiv(fiat, 1e6, sPre) / 2;
                if (target != 0) {
                    try w[i].router.contract_(w[i].id, int256(target), address(w[i].router)) {} catch {}
                }
            } else {
                try w[i].router.contraction(w[i].id, fiat, address(w[i].router)) {} catch {}
            }
            _check(i, sPre, mpPre, supply, 0);
        }
    }

    function nextBlock() external {
        _accrue();
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + 2);
    }

    /// @dev Time passes, up to 30 days, and the rate stays fresh
    function warp(uint256 seed) external {
        _accrue();
        vm.roll(block.number + 1);
        vm.warp(vm.getBlockTimestamp() + bound(seed, 1, 30 days));
        _accrue();
    }

    /// @dev The Allocator posts, reposts, or switches off the doors of the desk-on core. Each price is zero or a
    /// share of the live street price between one half and 120 percent of it
    function post(uint256 seedF, uint256 seedR) external {
        uint256 s = _street(0);
        uint256 pFwd = _price(seedF, s);
        uint256 pRev = _price(seedR, s);
        try w[0].core.setOtcPrices(w[0].id, pFwd, pRev) {} catch {}
    }

    function _price(uint256 seed, uint256 s) internal pure returns (uint256) {
        uint256 pick = seed % 5;
        if (pick == 0) return 0;
        return Math.mulDiv(s, 5_000 + (seed / 5) % 7_001, 10_000); // 50 to 120 percent
    }

    /// @dev A fixed opening script, so every run has driven both doors and a held push whatever the seed: the
    /// doors open, a purchase and a sale fill at the desk, a month passes, and a push then a sale follow
    function prelude() external {
        uint256 s = _street(0);
        w[0].core.setOtcPrices(w[0].id, s / 2, s / 2);
        this.nextBlock();
        this.buy(400e6, false);
        this.nextBlock();
        this.sell(20, false);
        this.nextBlock();
        this.buy(2_000e6, true);
        this.warp(30 days);
        s = _street(0);
        w[0].core.setOtcPrices(w[0].id, s / 2, s / 2);
        this.nextBlock();
        this.sell(50, true);
        this.nextBlock();
        this.sell(30, false);
    }

    /// @dev An oracle print inside the gate's band, on both cores, which share the rate source: up to one
    /// percent either way of the start rate
    function print(uint256 seed, bool down) external {
        uint256 b = bound(seed, 0, 100);
        uint256 rate = Math.mulDiv(i_oR0, down ? 10_000 - b : 10_000 + b, 10_000);
        vm.mockCall(i_rateSource, abi.encodeWithSelector(IRateSource.rate.selector), abi.encode(rate));
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract OtcDeskInvariantTest is OtcDeskFixture {
    OtcDeskHandler internal handler;

    function setUp() public override {
        super.setUp(); // the desk-on core, with its currency and funded hub
        VifiGovernance onGovernance = governance;
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        OtcDeskHandler.World memory on = OtcDeskHandler.World({core: meta, router: router, id: id});

        MetaVifi offCore = _deployGovernedCore(RR_MAX);
        TestSwapper offRouter = new TestSwapper(Addresses.POOL_MANAGER, address(offCore));
        offCore.setVault(lp);
        ViFiFactory offFactory = _deployFactory(offCore);
        offCore.setFactory(address(offFactory));
        _deployKeeper(offCore, offFactory);
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(offCore), GENESIS_FLOAT);
        offCore.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        bytes32 offId = _createCurrency("NGN", PROVISION, GAMMA_20BPS, ALPHA_BPS);
        offCore.pushToHub(offId, HUB);
        OtcDeskHandler.World memory off = OtcDeskHandler.World({core: offCore, router: offRouter, id: offId});

        handler = new OtcDeskHandler(on, off, rateSource, GAMMA_20BPS);
        onGovernance.grantRole(onGovernance.ALLOCATOR_ROLE(), address(handler), 0);
        handler.prelude();
        bytes4[] memory selectors = new bytes4[](6);
        selectors[0] = OtcDeskHandler.buy.selector;
        selectors[1] = OtcDeskHandler.sell.selector;
        selectors[2] = OtcDeskHandler.nextBlock.selector;
        selectors[3] = OtcDeskHandler.warp.selector;
        selectors[4] = OtcDeskHandler.post.selector;
        selectors[5] = OtcDeskHandler.print.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetSender(makeAddr("invariantSender"));
    }

    /// @dev The opening script drove both doors, so the campaign never runs without a fill on each side
    function test_prelude_drivesBothDoors() public view {
        assertGt(handler.forwardFills(), 0, "a forward fill");
        assertGt(handler.reverseFills(), 0, "a reverse fill");
    }

    /// @dev The actor's result with the desk on stays at or below the larger of zero and its result with the desk
    /// off, plus the allowance the design accepts: the forward capacity times the price it was bought above the
    /// start, and the held-push bound. A few units cover rounding on each action
    function invariant_otc_actorNeverBeatsDeskOffBeyondTheAllowance() public view {
        int256 on = handler.result(0);
        int256 off = handler.result(1);
        int256 line = off > 0 ? off : int256(0);
        int256 slack = int256(handler.allowance()) + int256(handler.ops() * 10) + 10;
        assertLe(on, line + slack, "the desk added profit over the no-desk result");
    }

    /// @dev Every fill clears on the vault's side and within a band of the price at the call
    function invariant_otc_everyFillClearsOnTheVaultsSide() public view {
        assertFalse(handler.fillOffTheVaultsSide(), "a fill cleared on the wrong side or past a band");
    }

    /// @dev A fill the desk takes whole does not change the fiat supply
    function invariant_otc_aFillDoesNotChangeTheSupply() public view {
        assertFalse(handler.fillChangedSupply(), "a fill changed the supply");
    }
}
