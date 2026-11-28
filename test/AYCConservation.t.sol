// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN} from "src/interfaces/IBaseAYCAdapter.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {MetaVifi, BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {FractionalQuoteAYCAdapter} from "test/AYCMarkOrder.t.sol";
import {PoolUnlocker} from "test/utils/PoolUnlocker.sol";

/// @notice Drives the real core, vault and keeper with three quote-rounding venues. The venues' exact values
/// only fall by well under one raw unit in total, so every residual the campaign sees is rounding.
contract AYCConservationHandler is Test {
    // A venue holds at most 100e6, and a rate drop of 3e9 on a 1e18 scale costs it 100e6 * 3e9 / 1e18 raw units.
    uint256 internal constant MAX_RATE_DROP = 3e9;
    // One raw USDC unit of shares in an 18 decimal vault, below which a partial claim is refused.
    uint256 internal constant SHARES_PER_UNIT = 1e12;

    MetaVifi internal core;
    VifiUSDC internal vault;
    VifiKeeper internal keeper;
    MockUSDC internal usdc;
    address internal admin;
    address internal lp;
    FractionalQuoteAYCAdapter[3] internal venues;

    uint256 public deposited;
    uint256 public withdrawn;
    uint256 public maxPostMarkResidual;
    uint256 public maxPostMarkResidualNoFreeFloat;
    uint256 public claimReverts;
    uint256 public lossNotMarkedReverts;

    constructor(
        MetaVifi _core,
        VifiUSDC _vault,
        VifiKeeper _keeper,
        MockUSDC _usdc,
        address _admin,
        address _lp,
        FractionalQuoteAYCAdapter[3] memory _venues
    ) {
        core = _core;
        vault = _vault;
        keeper = _keeper;
        usdc = _usdc;
        admin = _admin;
        lp = _lp;
        venues = _venues;
    }

    function residualNow() public view returns (uint256) {
        uint256 booked = core.aU() + core.tU();
        (uint256 total,,) = core.aycStatus();
        uint256 backing = usdc.balanceOf(address(core)) + total;
        return booked > backing ? booked - backing : 0;
    }

    function deposit(uint256 seed) external {
        uint256 amount = bound(seed, 1e6, 300e6);
        usdc.mint(lp, amount);
        vm.prank(lp);
        try vault.deposit(amount, lp) {
            deposited += amount;
        } catch (bytes memory reason) {
            if (reason.length >= 4 && bytes4(reason) == Errors.Vault__LossNotMarked.selector) lossNotMarkedReverts++;
        }
    }

    function request(uint256 seed) external {
        uint256 balance = vault.balanceOf(lp);
        if (balance == 0) return;
        uint256 shares = bound(seed, 1, balance);
        vm.prank(lp);
        try vault.requestRedeem(shares, lp, lp) {} catch {}
    }

    function fulfill() external {
        vm.warp(block.timestamp + 3 days);
        try vault.fulfillEpoch() {} catch {}
    }

    function claim(uint256 seed) external {
        uint256 claimable = vault.maxRedeem(lp);
        if (claimable < SHARES_PER_UNIT) return;
        uint256 shares = seed % 3 == 0 ? claimable : bound(seed, SHARES_PER_UNIT, claimable);
        uint256 balanceBefore = usdc.balanceOf(lp);
        vm.prank(lp);
        try vault.redeem(shares, lp, lp) {
            withdrawn += usdc.balanceOf(lp) - balanceBefore;
        } catch (bytes memory reason) {
            // A partial claim worth less than one raw unit is refused by design.
            if (reason.length < 4 || bytes4(reason) != bytes4(keccak256("ZeroAssets()"))) claimReverts++;
        }
    }

    function deploy(uint256 venueSeed, uint256 amountSeed) external {
        // A deposit may take idle USDC down to the buffer floor and no lower.
        uint256 idle = usdc.balanceOf(address(core));
        uint256 floor_ = core.navL() / BUFFER_FLOOR_DIVISOR;
        if (idle <= floor_) return;
        uint256 room = idle - floor_;
        uint256 amount = bound(amountSeed, 1, room > 40e6 ? 40e6 : room);
        vm.prank(admin);
        try core.deployIdle(address(venues[venueSeed % 3]), amount) {} catch {}
    }

    function wobble(uint256 venueSeed, uint256 dropSeed) external {
        venues[venueSeed % 3].setRate(1e18 - bound(dropSeed, 0, MAX_RATE_DROP));
    }

    function mark() external {
        // A mark books a loss against the unreserved float only. With none left it cannot clear the one unit
        // that drawFloat tolerates, so that state is bounded by the dust instead of required to be zero.
        bool noFreeFloat = core.aU() <= core.aResU();
        try keeper.markYield() {
            uint256 residual = residualNow();
            if (noFreeFloat) {
                if (residual > maxPostMarkResidualNoFreeFloat) maxPostMarkResidualNoFreeFloat = residual;
            } else if (residual > maxPostMarkResidual) {
                maxPostMarkResidual = residual;
            }
        } catch {}
    }
}

/// @notice A stateful campaign over the real core, vault and keeper with three one-unit quote-rounding venues.
/// Deposits, redemption requests, epoch fulfilment, claims, deployments, rate wobble and marks run in any
/// order, and the vault stays priced, its claims stay payable and no value is created.
/// forge-config: pr.invariant.runs = 300
/// forge-config: pr.invariant.depth = 120
/// forge-config: ci.invariant.runs = 300
/// forge-config: ci.invariant.depth = 120
contract AYCConservationTest is Test {
    uint256 internal constant LP_SEED = 3_000e6;

    MockUSDC internal usdc;
    MetaVifi internal core;
    VifiUSDC internal vault;
    VifiKeeper internal keeper;
    AYCConservationHandler internal handler;
    address internal lp = makeAddr("lp");

    function setUp() public {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        VifiGovernance governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: address(this),
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        PoolUnlocker pool = new PoolUnlocker();
        core = new MetaVifi(
            address(usdc),
            address(pool),
            1.5e18,
            address(governance),
            7 days,
            1 days,
            2_500,
            MetaVifi.TerminationParams({
                thetaMinFloor: 0.01e18,
                thetaMinCeiling: 0.1e18,
                graceWindow: 7 days,
                graceWindowFloor: 1 days,
                graceWindowCeiling: 30 days
            }),
            DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
        );
        governance.bindMetaVifi(address(core));
        keeper = new VifiKeeper(
            address(governance),
            IPoolManager(address(pool)),
            core,
            ViFiFactory(address(0)),
            ISignatureTransfer(address(0))
        );
        governance.bindKeeper(address(keeper));
        core.setKeeper(address(keeper));
        vault = new VifiUSDC(address(core), address(usdc), address(governance), 1 days, 2 days);
        core.setVault(address(vault));
        governance.bindVault(address(vault));

        FractionalQuoteAYCAdapter[3] memory venues;
        for (uint256 i = 0; i < venues.length; i++) {
            venues[i] = new FractionalQuoteAYCAdapter(address(core), address(usdc));
        }
        usdc.mint(lp, LP_SEED);
        vm.startPrank(lp);
        IERC20(address(usdc)).approve(address(vault), type(uint256).max);
        vault.deposit(LP_SEED, lp);
        vm.stopPrank();
        for (uint256 i = 0; i < venues.length; i++) {
            core.listAdapter(
                address(venues[i]),
                DataTypes.AdmissionParams(100e6, 2_000, 21 days, 7 days, AYC_READ_GAS_MIN, AYC_WRITE_GAS_MIN)
            );
        }
        for (uint256 i = 0; i < venues.length; i++) {
            core.deployIdle(address(venues[i]), 90e6);
        }

        handler = new AYCConservationHandler(core, vault, keeper, usdc, address(this), lp, venues);
        targetContract(address(handler));
    }

    function _lossOfOneUnitOnEveryVenue() internal {
        handler.wobble(0, 1);
        handler.wobble(1, 1);
        handler.wobble(2, 1);
    }

    function test_mark_withFreeFloatBooksTheUnit() public {
        handler.request(type(uint256).max - 1);
        handler.fulfill();
        _lossOfOneUnitOnEveryVenue();

        assertGe(core.aU() - core.aResU(), 1, "an unreserved unit is left");
        assertEq(handler.residualNow(), 1, "every venue lost a unit and the reserve covers two");
        handler.mark();

        assertEq(handler.residualNow(), 0, "the mark books the unit from the free float");
        assertEq(handler.maxPostMarkResidual(), 0);
        assertEq(handler.maxPostMarkResidualNoFreeFloat(), 0);
    }

    function test_mark_withNoFreeFloatLeavesTheToleratedUnitAndTheClaimPaysItLess() public {
        // A dust request and a deposit settle first, so the next reservation rounds up to the whole float.
        handler.request(18_057);
        handler.deposit(1_749_584_028);
        handler.fulfill();
        handler.wobble(999_999_999_999_999_999, 6_276);
        handler.wobble(4_621, 2_503_108_016);
        handler.request(type(uint256).max - 1);
        handler.fulfill();
        handler.wobble(15_233, 927_187_167);

        assertEq(core.aU(), core.aResU(), "the whole float is reserved");
        assertEq(handler.residualNow(), 1, "every venue lost a unit and the reserve covers two");
        handler.mark();

        assertEq(handler.residualNow(), 1, "the mark has no free float to book the unit from");
        assertEq(handler.maxPostMarkResidualNoFreeFloat(), 1);
        assertEq(handler.maxPostMarkResidual(), 0);
        (uint256 reserved, uint256 backing, bool lossMarked) = core.vaultLiquidity();
        assertTrue(lossMarked, "the tolerated unit keeps vault pricing open");
        assertEq(backing, reserved, "the claim backing holds");

        uint256 claimable = vault.maxRedeem(lp);
        uint256 balanceBefore = usdc.balanceOf(lp);
        vm.prank(lp);
        vault.redeem(claimable, lp, lp);
        assertEq(usdc.balanceOf(lp) - balanceBefore, reserved - 1, "the claim pays the unit less");
    }

    function invariant_residualNeverAboveOneUnitFromRoundingAlone() public view {
        assertLe(handler.residualNow(), 1, "pre-mark residual above the one-unit dust");
    }

    function invariant_postMarkResidualZero() public view {
        assertEq(handler.maxPostMarkResidual(), 0, "a mark with free float leaves a residual");
    }

    function invariant_postMarkResidualWithoutFreeFloatWithinDust() public view {
        assertLe(handler.maxPostMarkResidualNoFreeFloat(), 1, "a mark with no free float leaves more than the dust");
    }

    function invariant_vaultStaysPricedAndClaimsPayable() public view {
        (uint256 reserved, uint256 backing, bool lossMarked) = core.vaultLiquidity();
        assertTrue(lossMarked, "vault pricing closed by rounding");
        assertEq(backing, reserved, "claim backing short by rounding");
    }

    function invariant_lpNeverWithdrawsMoreThanItPutIn() public view {
        assertLe(handler.withdrawn(), LP_SEED + handler.deposited(), "value created");
    }

    function invariant_depositNeverRefusedForAnUnmarkedLoss() public view {
        assertEq(handler.lossNotMarkedReverts(), 0, "a deposit was refused with Vault__LossNotMarked");
    }

    function invariant_reservationNeverExceedsFloat() public view {
        assertLe(core.aResU(), core.aU(), "aResU above aU");
    }

    function invariant_claimsNeverRevert() public view {
        assertEq(handler.claimReverts(), 0, "a claim reverted");
    }
}
