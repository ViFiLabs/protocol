// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS} from "test/utils/AycCaps.sol";
import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {GasScriptedVenue} from "test/utils/GasScriptedVenue.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";

/// @notice The loss raise and a holder's claim with the largest launch venue mix the listing bound admits, one
/// venue at the Prime adapter's suite caps and four at the caps of the lightest launch venue, three of which burn
/// every read. The raise cuts the rent and the claim reads the venues for the holders' share, so both read every
/// venue and refuse below their floor
contract AYCRaiseBurningVenuesTest is ForcedTerminationFixture {
    uint256 internal constant TX_GAS = 16_777_216;
    uint256 internal constant CURRENCIES = 3;
    // The lightest launch venue's caps from config.toml
    uint256 internal constant LIGHT_READ = 90_000;
    uint256 internal constant LIGHT_WRITE = 280_000;
    // The Prime adapter's read cap in this fixture
    uint256 internal constant ADAPTER_READ = 300_000;
    uint256 internal constant HOLDER_MINT = 10_000e6;
    uint256 internal constant BURNERS = 3;
    // The calls of one read of a venue's value, and the frames below the floor check of the residual read
    uint256 internal constant VALUE_READS = 3;
    // The vault's share of a fee, so that the Guarantors keep the rest
    uint256 internal constant GUARANTOR_SHARE_ALPHA_BPS = 6_000;

    GasScriptedVenue internal big;
    GasScriptedVenue[] internal burners;
    address internal holder;
    uint256 internal holderFiat;

    function setUp() public override {
        super.setUp();
        holder = makeAddr("holder");
        fundUSDC(lp, (CURRENCIES + 2) * PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), (CURRENCIES + 2) * PROVISION);
        vault.deposit((CURRENCIES + 2) * PROVISION, lp);
        vm.stopPrank();

        big = _list();
        for (uint256 i = 0; i < BURNERS; i++) {
            burners.push(_list());
        }
        for (uint256 i = 0; i < CURRENCIES; i++) {
            _open(string.concat("C", vm.toString(i + 1)));
        }
        id = ids[0];
        fundUSDC(address(router), HOLDER_MINT);
        holderFiat = router.expansion(id, HOLDER_MINT, holder);
        meta.deployIdle(address(big), deployableIdleOf(meta));
    }

    function _list() internal returns (GasScriptedVenue v) {
        v = new GasScriptedVenue(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(v),
            DataTypes.AdmissionParams(
                OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, LIGHT_READ, LIGHT_WRITE
            )
        );
    }

    function _closed() internal view returns (uint256 count) {
        for (uint256 i = 0; i < ids.length; i++) {
            if (meta.currency(ids[i]).terminated) count++;
        }
    }

    function _burn() internal {
        for (uint256 i = 0; i < burners.length; i++) {
            burners[i].scriptReads(GasScriptedVenue.Mode.Burn, 0);
        }
    }

    /// @dev The raise at a gas limit, after the big venue loses all it holds, undone afterwards: whether it
    /// completed, the gas it used and how many currencies it closed
    function _raise(uint256 gasLimit) internal returns (bool ok, uint256 used, uint256 closed) {
        uint256 snap = vm.snapshotState();
        big.lose(IERC20(Addresses.USDC).balanceOf(address(big)));
        uint256 before_ = gasleft();
        (ok,) = address(keeper).call{gas: gasLimit}(abi.encodeCall(keeper.realizeForLoss, ()));
        used = before_ - gasleft();
        closed = ok ? _closed() : 0;
        vm.revertToState(snap);
    }

    /// @dev The raise that every honest venue gets through is the reference: with three burners it uses more gas, and
    /// it still closes every currency and cuts the rent inside one transaction at 2^24 gas
    function test_realizeForLoss_threeBurningVenuesBesideTwoCompleteInOneTransaction() public {
        (bool okHonest, uint256 usedHonest, uint256 closedHonest) = _raise(TX_GAS);
        assertTrue(okHonest, "the raise completes with honest venues");
        assertEq(closedHonest, CURRENCIES, "and closes every currency");

        _burn();
        (bool ok, uint256 used, uint256 closed) = _raise(TX_GAS);
        assertTrue(ok, "the raise completes with three burning venues at the transaction gas cap");
        assertEq(closed, CURRENCIES, "and closes every currency");
        console.log("the raise closes every currency; gas used with honest venues", usedHonest);
        console.log("the raise closes every currency; gas used with three burners", used);
        assertLt(used, TX_GAS, "inside one transaction");
        assertGt(used, usedHonest, "the burners cost gas");
        // Each burner burns two caps in every read of the venues: its valuation, then its principal
        assertGe(used - usedHonest, BURNERS * 2 * LIGHT_READ, "at least one read of every burner more");
    }

    /// @dev A holder's claim reads every venue for its share of a loss, so it has its own floor: one read of every
    /// venue's value, three capped calls each, held back by one frame more than the check's own. Below it the claim
    /// reverts as a whole and burns no FT; above it the same claim is paid
    function test_claimFiat_belowTheResidualFloorRevertsAsAWhole() public {
        big.lose(IERC20(Addresses.USDC).balanceOf(address(big)));
        keeper.realizeForLoss();
        assertTrue(meta.currency(id).terminated, "the raise closed the holder's currency");
        _burn();

        uint256 budget = VALUE_READS * (ADAPTER_READ + (BURNERS + 1) * LIGHT_READ);
        uint256 required = _ceil64(_ceil64(budget));
        uint256 ftBefore = meta.currency(id).ft.balanceOf(holder);

        vm.prank(holder);
        (bool ok, bytes memory ret) =
            address(meta).call{gas: required - 400_000}(abi.encodeCall(meta.claimFiat, (id, holderFiat)));
        assertFalse(ok, "a claim below the floor reverts");
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector, "with the floor's error");
        (, uint256 reported) = abi.decode(_args(ret), (uint256, uint256));
        assertEq(reported, required, "which reports the floor of one read of every venue and one more frame");
        assertEq(meta.currency(id).ft.balanceOf(holder), ftBefore, "and burns nothing");

        vm.prank(holder);
        (ok,) = address(meta).call{gas: TX_GAS}(abi.encodeCall(meta.claimFiat, (id, holderFiat)));
        assertTrue(ok, "the same claim is paid with the gas to read every burner");
        assertEq(meta.currency(id).ft.balanceOf(holder), 0, "and burns the holder's FT");
    }

    /// @dev A Guarantor's rent claim reads every venue to see whether a loss is waiting for the raise, so it has the
    /// same floor as a holder's claim, and the reads come before the hook settles the rent. Below it the claim
    /// reverts as a whole and settles nothing; above it the same claim is paid
    function test_claimRent_belowTheResidualFloorRevertsAsAWhole() public {
        bytes32 rentId = _openWithRent();
        _burn();
        uint256 budget = VALUE_READS * (ADAPTER_READ + (BURNERS + 1) * LIGHT_READ);
        uint256 required = _ceil64(_ceil64(budget));
        ssAMMHook hook = ssAMMHook(address(meta.currency(rentId).ssammKey.hooks));
        uint256 owed = hook.claimableRent(issuer);
        assertGt(owed, 0, "not vacuous: the Guarantor is owed rent");
        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(issuer);

        (bool ok, bytes memory ret) =
            address(meta).call{gas: required - 400_000}(abi.encodeCall(meta.claimRent, (rentId, issuer)));
        assertFalse(ok, "a claim below the floor reverts");
        assertEq(bytes4(ret), Errors.AYC__GasBelowFloor.selector, "with the floor's error");
        (, uint256 reported) = abi.decode(_args(ret), (uint256, uint256));
        assertEq(reported, required, "which reports the floor of one read of every venue and one more frame");
        assertEq(hook.claimableRent(issuer), owed, "and settles nothing");
        assertEq(IERC20(Addresses.USDC).balanceOf(issuer), usdcBefore, "nor pays");

        (ok,) = address(meta).call{gas: TX_GAS}(abi.encodeCall(meta.claimRent, (rentId, issuer)));
        assertTrue(ok, "the same claim is paid with the gas to read every burner");
        assertEq(IERC20(Addresses.USDC).balanceOf(issuer) - usdcBefore, owed, "and pays the rent");
    }

    /// @dev A fourth currency whose fee is not all the vault's, with one expansion in it: the fixture's currencies
    /// give the Guarantors no share, so none of them has rent to claim
    function _openWithRent() internal returns (bytes32 rentId) {
        fundUSDC(lp, PROVISION + PAD);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), PROVISION + PAD);
        vault.deposit(PROVISION + PAD, lp);
        vm.stopPrank();
        rentId = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "RNT",
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor("RNT"),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: FEE_20_BPS,
                thetaMin: THETA_MIN,
                alphaBps: GUARANTOR_SHARE_ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        fundUSDC(address(router), HOLDER_MINT);
        router.expansion(rentId, HOLDER_MINT, holder);
    }

    function _ceil64(uint256 x) internal pure returns (uint256) {
        return (x * 64 + 62) / 63;
    }

    function _args(bytes memory ret) internal pure returns (bytes memory args) {
        args = new bytes(ret.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = ret[i + 4];
        }
    }
}
