// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {MetaVifi, BUFFER_FLOOR_DIVISOR, AYC_ROUNDING_DUST} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {FractionalQuoteAYCAdapter} from "test/AYCMarkOrder.t.sol";
import {PoolUnlocker} from "test/utils/PoolUnlocker.sol";

/// @notice Drives the real core, vault and keeper with two quote-rounding venues. The venues' exact values
/// only fall by well under one raw unit in total, so every residual the campaign sees is rounding.
contract AYCConservationHandler is Test {
    // A venue holds at most 100e6, and a rate drop of 3e9 on a 1e18 scale costs it 100e6 * 3e9 / 1e18 raw units.
    uint256 internal constant MAX_RATE_DROP = 3e9;
    // One raw USDC unit of shares in an 18 decimal vault, below which a partial claim is refused.
    uint256 internal constant SHARES_PER_UNIT = 1e12;
    // The most USDC one gain call sends a venue, 6 dp
    uint256 internal constant MAX_GAIN = 5e6;
    /// @dev One deposit in this many is below one USDC, down to a single raw unit
    uint256 internal constant DUST_ONE_IN = 4;
    uint256 internal constant DUST_USDC = 1e6 - 1;
    uint256 internal constant DUST_SHIFT = 128;

    MetaVifi internal metaVifi;
    VifiUSDC internal vault;
    VifiKeeper internal keeper;
    MockUSDC internal usdc;
    address internal admin;
    address internal lp;
    FractionalQuoteAYCAdapter[2] internal venues;

    uint256 public deposited;
    uint256 public withdrawn;
    /// @dev USDC minted straight to a venue, which its next mark may book as yield
    uint256 public gained;
    uint256 public maxPostMarkResidual;
    uint256 public maxPostMarkResidualNoFreeFloat;
    uint256 public claimReverts;
    uint256 public lossNotMarkedReverts;
    /// @dev Calls that landed and calls refused by name, per action
    mapping(bytes4 => uint256) public landed;
    mapping(bytes4 => uint256) public refused;
    /// @dev Calls that reverted with an error the design does not name for them, the first of them
    uint256 public unclassifiedReverts;
    bytes4 public firstUnclassifiedAction;
    bytes public firstUnclassifiedReason;

    constructor(
        MetaVifi _metaVifi,
        VifiUSDC _vault,
        VifiKeeper _keeper,
        MockUSDC _usdc,
        address _admin,
        address _lp,
        FractionalQuoteAYCAdapter[2] memory _venues
    ) {
        metaVifi = _metaVifi;
        vault = _vault;
        keeper = _keeper;
        usdc = _usdc;
        admin = _admin;
        lp = _lp;
        venues = _venues;
    }

    function residualNow() public view returns (uint256) {
        uint256 booked = metaVifi.aU() + metaVifi.tU();
        (uint256 total,,) = metaVifi.aycStatus();
        uint256 backing = usdc.balanceOf(address(metaVifi)) + total;
        return booked > backing ? booked - backing : 0;
    }

    function deposit(uint256 seed) external {
        uint256 amount = (seed >> DUST_SHIFT) % DUST_ONE_IN == 1 ? bound(seed, 1, DUST_USDC) : bound(seed, 1e6, 300e6);
        usdc.mint(lp, amount);
        vm.prank(lp);
        try vault.deposit(amount, lp) {
            landed[this.deposit.selector]++;
            deposited += amount;
        } catch (bytes memory reason) {
            if (reason.length >= 4 && bytes4(reason) == Errors.Vault__LossNotMarked.selector) {
                lossNotMarkedReverts++;
            } else if (_selector(reason) == Errors.Vault__PriceUndefined.selector) {
                // The LP has claimed every share, so no share price stands until a deposit opens one
                refused[this.deposit.selector]++;
            } else if (
                _selector(reason) == Errors.Vault__FirstDepositTooSmall.selector && vault.totalSupply() == 0
                    && amount <= DUST_USDC
            ) {
                // A dust draw into an empty vault is below the first deposit's floor
                refused[this.deposit.selector]++;
            } else {
                _unclassified(this.deposit.selector, reason);
            }
        }
    }

    function request(uint256 seed) external {
        uint256 balance = vault.balanceOf(lp);
        if (balance == 0) return;
        uint256 shares = bound(seed, 1, balance);
        vm.prank(lp);
        try vault.requestRedeem(shares, lp, lp) {
            landed[this.request.selector]++;
        } catch (bytes memory reason) {
            _unclassified(this.request.selector, reason);
        }
    }

    /// @dev An epoch that is already priced and not yet fully paid keeps the settlement slot, so a second strike is
    /// refused by name
    function fulfill() external {
        vm.warp(block.timestamp + 3 days);
        try vault.fulfillEpoch() {
            landed[this.fulfill.selector]++;
        } catch (bytes memory reason) {
            if (_selector(reason) == Errors.Vault__AlreadyFulfilled.selector) {
                refused[this.fulfill.selector]++;
            } else {
                _unclassified(this.fulfill.selector, reason);
            }
        }
    }

    function claim(uint256 seed) external {
        uint256 claimable = vault.maxRedeem(lp);
        if (claimable < SHARES_PER_UNIT) return;
        uint256 shares = seed % 3 == 0 ? claimable : bound(seed, SHARES_PER_UNIT, claimable);
        uint256 balanceBefore = usdc.balanceOf(lp);
        vm.prank(lp);
        try vault.redeem(shares, lp, lp) {
            landed[this.claim.selector]++;
            withdrawn += usdc.balanceOf(lp) - balanceBefore;
        } catch (bytes memory reason) {
            // A partial claim worth less than one raw unit is refused by design.
            if (reason.length < 4 || bytes4(reason) != bytes4(keccak256("Vault__ZeroAssets()"))) {
                claimReverts++;
            } else {
                refused[this.claim.selector]++;
            }
        }
    }

    function deploy(uint256 venueSeed, uint256 amountSeed) external {
        // A deposit may take idle USDC down to the buffer floor and no lower.
        uint256 idle = usdc.balanceOf(address(metaVifi));
        uint256 floor_ = metaVifi.navL() / BUFFER_FLOOR_DIVISOR;
        if (idle <= floor_) return;
        uint256 room = idle - floor_;
        uint256 amount = bound(amountSeed, 1, room > 40e6 ? 40e6 : room);
        vm.prank(admin);
        try metaVifi.deployIdle(address(venues[venueSeed % 2]), amount) {
            landed[this.deploy.selector]++;
        } catch (bytes memory reason) {
            // A venue takes principal up to its listed cap and refuses the deposit that would pass it
            if (_selector(reason) == Errors.AYC__ExposureCapExceeded.selector) {
                refused[this.deploy.selector]++;
            } else {
                _unclassified(this.deploy.selector, reason);
            }
        }
    }

    function wobble(uint256 venueSeed, uint256 dropSeed) external {
        venues[venueSeed % 2].setRate(1e18 - bound(dropSeed, 0, MAX_RATE_DROP));
        landed[this.wobble.selector]++;
    }

    /// @dev A venue earns: USDC arrives in it, and its next mark books what the gain ceiling lets through. The rate
    /// stays under one, because a venue that quotes above par holds value the venue cannot pay out, which a claim
    /// would then wait on
    function gain(uint256 venueSeed, uint256 amountSeed) external {
        uint256 amount = bound(amountSeed, 1, MAX_GAIN);
        usdc.mint(address(venues[venueSeed % 2]), amount);
        gained += amount;
        landed[this.gain.selector]++;
    }

    function mark() external {
        // A mark books a loss against the unreserved float only. With none left it cannot clear the one unit
        // that drawFloat tolerates, so that state is bounded by the dust instead of required to be zero.
        bool noFreeFloat = metaVifi.aU() <= metaVifi.aResU();
        try keeper.markYield() {
            landed[this.mark.selector]++;
            uint256 residual = residualNow();
            if (noFreeFloat) {
                if (residual > maxPostMarkResidualNoFreeFloat) maxPostMarkResidualNoFreeFloat = residual;
            } else if (residual > maxPostMarkResidual) {
                maxPostMarkResidual = residual;
            }
        } catch (bytes memory reason) {
            _unclassified(this.mark.selector, reason);
        }
    }

    function _selector(bytes memory reason) internal pure returns (bytes4) {
        return reason.length >= 4 ? bytes4(reason) : bytes4(0);
    }

    /// @dev A revert the design does not name for the action: it fails `invariant_noUnclassifiedRevert`
    function _unclassified(bytes4 action, bytes memory reason) internal {
        if (unclassifiedReverts == 0) {
            firstUnclassifiedAction = action;
            firstUnclassifiedReason = reason;
        }
        unclassifiedReverts++;
    }
}

/// @notice A stateful campaign over the real core, vault and keeper with two one-unit quote-rounding venues, the most a listing admits at the suite caps.
/// Deposits, redemption requests, epoch fulfilment, claims, deployments, rate wobble and marks run in any
/// order, and the vault stays priced, its claims stay payable and no value is created.
/// forge-config: pr.invariant.runs = 300
/// forge-config: pr.invariant.depth = 120
/// forge-config: ci.invariant.runs = 300
/// forge-config: ci.invariant.depth = 120
/// forge-config: nightly.invariant.runs = 300
/// forge-config: nightly.invariant.depth = 120
contract AYCConservationTest is Test {
    uint256 internal constant LP_SEED = 3_000e6;

    MockUSDC internal usdc;
    MetaVifi internal metaVifi;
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
        metaVifi = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
                        address(usdc),
                        address(pool),
                        1.5e18,
                        address(governance),
                        7 days,
                        1 days,
                        2_500,
                        MetaVifi.TerminationParams({
                            thetaMinFloor: 0.01e18,
                            thetaMinCeiling: 0.5e18,
                            graceWindow: 7 days,
                            graceWindowFloor: 1 days,
                            graceWindowCeiling: 30 days,
                            pendingLossWindow: 7 days
                        }),
                        address(this)
                    )
                ),
                DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
            )
        );
        governance.bindMetaVifi(address(metaVifi));
        keeper = new VifiKeeper(
            address(governance),
            IPoolManager(address(pool)),
            metaVifi,
            ViFiFactory(address(0)),
            ISignatureTransfer(address(0))
        );
        governance.bindKeeper(address(keeper));
        metaVifi.setKeeper(address(keeper));
        vault = newVault(address(metaVifi), address(usdc), address(governance), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        governance.bindVault(address(vault));

        FractionalQuoteAYCAdapter[2] memory venues;
        for (uint256 i = 0; i < venues.length; i++) {
            venues[i] = new FractionalQuoteAYCAdapter(address(metaVifi), address(usdc));
        }
        usdc.mint(lp, LP_SEED);
        vm.startPrank(lp);
        IERC20(address(usdc)).approve(address(vault), type(uint256).max);
        vault.deposit(LP_SEED, lp);
        vm.stopPrank();
        for (uint256 i = 0; i < venues.length; i++) {
            metaVifi.listAdapter(
                address(venues[i]),
                DataTypes.AdmissionParams(
                    100e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
                )
            );
        }
        for (uint256 i = 0; i < venues.length; i++) {
            metaVifi.deployIdle(address(venues[i]), 90e6);
        }

        handler = new AYCConservationHandler(metaVifi, vault, keeper, usdc, address(this), lp, venues);
        targetContract(address(handler));
    }

    /// @dev Every action lands once from the opening state, so the campaign below never lacks a path whatever
    /// sequence it draws, and none of them reverts
    function test_handler_everyActionLandsOnce() public {
        handler.deposit(100e6);
        handler.deploy(0, 5e6);
        handler.gain(1, 2e6);
        handler.wobble(0, 5);
        handler.mark();
        handler.request(type(uint256).max - 1);
        handler.fulfill();
        handler.claim(0);

        bytes4[7] memory actions = [
            AYCConservationHandler.deposit.selector,
            AYCConservationHandler.request.selector,
            AYCConservationHandler.fulfill.selector,
            AYCConservationHandler.claim.selector,
            AYCConservationHandler.deploy.selector,
            AYCConservationHandler.gain.selector,
            AYCConservationHandler.mark.selector
        ];
        for (uint256 i = 0; i < actions.length; i++) {
            assertGt(
                handler.landed(actions[i]),
                0,
                string.concat("an action never landed in the opening script: ", vm.toString(actions[i]))
            );
        }
        assertGt(handler.landed(AYCConservationHandler.wobble.selector), 0);
        assertEq(handler.unclassifiedReverts(), 0, "an opening action reverted");
        assertEq(handler.claimReverts(), 0);
    }

    /// @dev With no currency to credit a venue's gain to, a mark books nothing: the books and the vault's price do not
    /// move, and the LP's claim still pays in full from the float
    function test_gain_withNoCurrencyToCreditTheMarkBooksNothing() public {
        uint256 price0 = vault.sharePrice();
        uint256 booked0 = metaVifi.aU() + metaVifi.tU();
        handler.gain(0, 4e6);
        handler.gain(1, 4e6);
        // A mark books a venue's gain at the listed rate for the time since its clock started
        vm.warp(block.timestamp + 30 days);
        handler.mark();
        assertEq(handler.landed(AYCConservationHandler.mark.selector), 1, "the mark landed");
        assertEq(metaVifi.aU() + metaVifi.tU(), booked0, "the mark booked nothing");
        assertEq(vault.sharePrice(), price0, "the price did not move");
        assertEq(handler.residualNow(), 0, "a gain leaves no residual");

        handler.request(type(uint256).max - 1);
        // The first strike prices the empty epoch the setUp deposit opened, and the second the epoch of the request
        handler.fulfill();
        handler.fulfill();
        handler.claim(0);
        assertGt(handler.withdrawn(), 0, "the claim paid");
        assertEq(handler.claimReverts(), 0);
        assertEq(handler.unclassifiedReverts(), 0);
    }

    /// @dev Logs what the last run landed and was refused by name, so a campaign that silently stopped reaching an
    /// action is visible in `-vv` output
    function afterInvariant() public {
        emit log_named_uint("landed deposit", handler.landed(AYCConservationHandler.deposit.selector));
        emit log_named_uint("refused deposit", handler.refused(AYCConservationHandler.deposit.selector));
        emit log_named_uint("landed request", handler.landed(AYCConservationHandler.request.selector));
        emit log_named_uint("landed fulfill", handler.landed(AYCConservationHandler.fulfill.selector));
        emit log_named_uint("refused fulfill", handler.refused(AYCConservationHandler.fulfill.selector));
        emit log_named_uint("landed claim", handler.landed(AYCConservationHandler.claim.selector));
        emit log_named_uint("refused claim", handler.refused(AYCConservationHandler.claim.selector));
        emit log_named_uint("landed deploy", handler.landed(AYCConservationHandler.deploy.selector));
        emit log_named_uint("refused deploy", handler.refused(AYCConservationHandler.deploy.selector));
        emit log_named_uint("landed wobble", handler.landed(AYCConservationHandler.wobble.selector));
        emit log_named_uint("landed gain", handler.landed(AYCConservationHandler.gain.selector));
        emit log_named_uint("landed mark", handler.landed(AYCConservationHandler.mark.selector));
        emit log_named_uint("USDC the venues earned", handler.gained());
    }

    function _lossOfOneUnitOnEveryVenue() internal {
        handler.wobble(0, 1);
        handler.wobble(1, 1);
    }

    function test_mark_withFreeFloatBooksTheUnit() public {
        handler.request(type(uint256).max - 1);
        handler.fulfill();
        _lossOfOneUnitOnEveryVenue();

        assertGe(metaVifi.aU() - metaVifi.aResU(), 1, "an unreserved unit is left");
        assertEq(handler.residualNow(), 1, "every venue lost a unit and the reserve covers one");
        handler.mark();

        assertEq(handler.residualNow(), 0, "the mark books the unit from the free float");
        assertEq(handler.maxPostMarkResidual(), 0);
        assertEq(handler.maxPostMarkResidualNoFreeFloat(), 0);
    }

    /// @dev With two venues the reservation of every share leaves a unit of the float free, so the mark books the
    /// unit a loss on each venue leaves, the vault stays priced and the claim pays in full
    function test_claim_afterTheMarkBooksTheUnitPaysInFull() public {
        handler.request(type(uint256).max - 1);
        handler.fulfill();
        _lossOfOneUnitOnEveryVenue();
        handler.mark();

        (uint256 reserved, uint256 backing, bool lossMarked) = metaVifi.vaultLiquidity();
        assertTrue(lossMarked, "vault pricing stays open");
        assertEq(backing, reserved, "the claim backing holds");

        uint256 claimable = vault.maxRedeem(lp);
        uint256 balanceBefore = usdc.balanceOf(lp);
        vm.prank(lp);
        vault.redeem(claimable, lp, lp);
        assertEq(usdc.balanceOf(lp) - balanceBefore, reserved, "the claim pays in full");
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
        (uint256 reserved, uint256 backing, bool lossMarked) = metaVifi.vaultLiquidity();
        assertTrue(lossMarked, "vault pricing closed by rounding");
        assertEq(backing, reserved, "claim backing short by rounding");
    }

    function invariant_lpNeverWithdrawsMoreThanItPutIn() public view {
        assertLe(handler.withdrawn(), LP_SEED + handler.deposited() + handler.gained(), "value created");
    }

    function invariant_depositNeverRefusedForAnUnmarkedLoss() public view {
        assertEq(handler.lossNotMarkedReverts(), 0, "a deposit was refused with Vault__LossNotMarked");
    }

    function invariant_reservationNeverExceedsFloat() public view {
        assertLe(metaVifi.aResU(), metaVifi.aU(), "aResU above aU");
    }

    function invariant_claimsNeverRevert() public view {
        assertEq(handler.claimReverts(), 0, "a claim reverted");
    }

    /// @dev Every call that reverts does so with an error the design names for it
    function invariant_noUnclassifiedRevert() public view {
        assertEq(
            handler.unclassifiedReverts(),
            0,
            string.concat(
                "a handler call reverted with an unnamed error: ",
                vm.toString(handler.firstUnclassifiedAction()),
                " ",
                vm.toString(handler.firstUnclassifiedReason())
            )
        );
    }

    /// @dev The dollars the core books never exceed the USDC that entered it and the venues, less what the LP took
    /// out, up to the one unit of rounding the core tolerates: a gain a mark books came from USDC a venue received
    function invariant_bookedNeverExceedsTheUsdcThatEntered() public view {
        assertLe(
            metaVifi.aU() + metaVifi.tU(),
            LP_SEED + handler.deposited() + handler.gained() - handler.withdrawn() + AYC_ROUNDING_DUST,
            "the core books more dollars than ever entered it"
        );
    }
}
