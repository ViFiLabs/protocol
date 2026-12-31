// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {BackingBound} from "test/BackingBound.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Real core, real `VifiUSDC`, a real NGN currency and a real Morpho venue on a Base fork. Redeemers
/// request and are priced through the vault, the manager fee accrues through the vault, and holders of the
/// currency's vFiat buy through the VARQ pool. The only simulated event is the venue loss, made by moving
/// Morpho shares out of the adapter
abstract contract HolderCutFixture is ForkFixture {
    uint256 internal constant LP_SEED = 200_000e6;
    uint256 internal constant DAVE_SEED = 100_000e6;
    uint256 internal constant EXPAND = 20_000e6; // the first vFiat holder's expansion
    uint256 internal constant EXPAND_SECOND = 7_500e6; // the second vFiat holder's expansion
    uint256 internal constant KEEP_IDLE = 25_000e6; // idle USDC left in the core
    uint256 internal constant GAMMA_30BPS = 0.003e18;
    uint256 internal constant ALPHA_60PCT = 6_000;
    uint256 internal constant PREMIUM = 66650670505745287797;
    // How far into the holders' claims the loss reaches, in the tests that run a cut.
    uint256 internal constant HOLDERS_LOSS = 20_000e6;
    // The vault refuses a claim that lost more than this to venue rounding.
    uint256 internal constant MAX_CLAIM_FRICTION = 10;
    // Rounding in the cut: one unit per currency from the ceiling shares, one from the venue's share price.
    uint256 internal constant CUT_ROUNDING = 3;
    uint256 internal constant HALF_YEAR = 180 days;
    bytes4 internal constant PURSE_WAITS = bytes4(keccak256("Core__ManagerFeeWaitsForReservation(uint256,uint256)"));
    bytes4 internal constant RENT_WAITS = bytes4(keccak256("Core__RentWaitsForWriteDown(uint256)"));

    MetaVifi internal meta;
    VifiUSDC internal vault;
    ERC4626Adapter internal adapter;
    TestSwapper internal router;
    bytes32 internal id;
    bytes32[] internal ids;
    uint64 internal epoch;
    uint256 internal lpShares;
    uint256 internal daveShares;
    uint256 internal lpRequested; // the shares lp asked to redeem
    address internal dave = makeAddr("dave");
    address internal user = makeAddr("user");
    address internal user2 = makeAddr("user2");
    address internal feeTo = makeAddr("feeTo");
    IERC20 internal usdc = IERC20(Addresses.USDC);
    IERC4626 internal morpho = IERC4626(Addresses.MORPHO_PRIME_USDC);

    struct Snap {
        uint256 unbooked;
        uint256 aU;
        uint256 aResU;
        uint256 maxDraw;
        uint256 tU;
        uint256 bU;
        uint256 held;
    }

    function setUp() public virtual override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        vault = newVault(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
    }

    /*  fixture  */

    function _deposit(address who, uint256 amount) internal returns (uint256 shares) {
        fundUSDC(who, amount);
        vm.startPrank(who);
        usdc.approve(address(vault), amount);
        shares = vault.deposit(amount, who);
        vm.stopPrank();
    }

    function _createCurrency(string memory currencyName) internal returns (bytes32) {
        ssAMMHook hook = _deployHookFor(1_000);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor(currencyName),
                issuer: issuer,
                provision: 100_000e6,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA_30BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_60PCT,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    /// @dev Two vault holders; NGN admitted; two vFiat holders buy through the VARQ pool, so the fee books and the
    /// Guarantors' rent accrue; lp asks to redeem half its shares, dave too when `daveRequests`, and the epoch is
    /// fulfilled and funded, which books the 1% exit fee to the manager purse; the idle USDC above `KEEP_IDLE`
    /// goes to Morpho
    function _stage(uint256 expandFirst, uint256 expandSecond, bool daveRequests) internal {
        lpShares = _deposit(lp, LP_SEED);
        daveShares = _deposit(dave, DAVE_SEED);
        id = _createCurrency("NGN");
        ids.push(id);
        fundUSDC(address(router), expandFirst + expandSecond);
        router.expansion(id, expandFirst, user);
        if (expandSecond != 0) router.expansion(id, expandSecond, user2);
        vault.setFees(25, 100, 0, 0);
        lpRequested = lpShares / 2;
        vm.prank(lp);
        epoch = uint64(vault.requestRedeem(lpRequested, lp, lp));
        if (daveRequests) {
            vm.prank(dave);
            assertEq(vault.requestRedeem(daveShares / 2, dave, dave), epoch, "both ask in the same epoch");
        }
        (, uint64 eligible,,,,) = vault.epochAt(epoch);
        vm.warp(eligible);
        vault.fulfillEpoch();
        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(epoch);
        assertEq(paid, obligation, "the epoch is fully funded");
        meta.deployIdle(address(adapter), usdc.balanceOf(address(meta)) - KEEP_IDLE);
    }

    function _venueLoss(uint256 loss) internal {
        uint256 shares = morpho.convertToShares(loss);
        vm.prank(address(adapter));
        IERC20(address(morpho)).transfer(address(0xdead), shares);
    }

    /// @dev Shares the venue did not mark, which is what a recovery or a yield looks like from the core
    function _venueGain(uint256 amount) internal {
        fundUSDC(address(this), amount);
        usdc.approve(address(morpho), amount);
        morpho.deposit(amount, address(adapter));
    }

    /// @dev Two marks: the vault's capital and the raise absorb, the currency is force-terminated, then the
    /// termination release is booked
    function _markTwice() internal {
        keeper.markYield();
        keeper.markYield();
    }

    function _unbooked() internal view returns (uint256) {
        uint256 booked = BackingBound.mU(meta, ids);
        uint256 held = BackingBound.valueAum(meta);
        return booked > held ? booked - held : 0;
    }

    /// @dev Loses exactly what the vault's capital, the positions and the rent absorb, plus `cut`. A throwaway
    /// loss of the whole venue measures what everything ahead of the holders absorbs: what it left unbooked and,
    /// when the holders' claims were cut, what was cut off them
    function _lossIntoTheClaims(uint256 cut) internal returns (uint256 loss) {
        uint256 snap = vm.snapshotState();
        uint256 probe = adapter.valuationInUSDC();
        _venueLoss(probe);
        _markTwice();
        uint256 left = _unbooked();
        uint256 holders = meta.currency(id).sLossU;
        vm.revertToState(snap);
        loss = probe - left - holders + cut;
    }

    /// @dev The venue loses `_lossIntoTheClaims(cut)` and the mark runs twice
    function _crashInto(uint256 cut) internal returns (uint256 loss) {
        loss = _lossIntoTheClaims(cut);
        _venueLoss(loss);
        _markTwice();
    }

    function _snap() internal view returns (Snap memory s) {
        s.held = BackingBound.valueAum(meta);
        s.unbooked = _unbooked();
        s.aU = meta.aU();
        s.aResU = meta.aResU();
        s.maxDraw = meta.maxDraw();
        s.tU = meta.tU();
        s.bU = meta.currency(id).bU;
    }

    function _claimOf(address who) internal view returns (uint256 claim, uint256 fiat) {
        DataTypes.Currency memory c = meta.currency(id);
        fiat = c.ft.balanceOf(who);
        claim = Math.mulDiv(fiat, 1e18, c.lockedD) / USDC_TO_WAD;
    }

    /// @dev who claims all its vFiat. Returns the claim at the locked rate and what was paid
    function _claimFiat(address who) internal returns (uint256 claim, uint256 paid) {
        uint256 fiat;
        (claim, fiat) = _claimOf(who);
        DataTypes.Currency memory c = meta.currency(id);
        uint256 before = c.sU + c.sLossU;
        vm.prank(who);
        paid = meta.claimFiat(id, fiat);
        DataTypes.Currency memory after_ = meta.currency(id);
        assertEq(before - (after_.sU + after_.sLossU), claim, "the escrow and the cut fall by the whole claim");
    }

    /// @dev What the cut leaves a claim, from the ledger: the claim times the share of the escrow still standing
    function _paysOnTheLedger(uint256 claim) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 owed = c.sU + c.sLossU;
        return owed == 0 ? 0 : Math.mulDiv(claim, c.sU, owed);
    }

    function _claimRent() internal returns (uint256 owed, uint256 paid) {
        owed = ssAMMHook(address(meta.currency(id).ssammKey.hooks)).claimableRent(issuer);
        paid = meta.claimRent(id, issuer);
    }

    /// @dev The issuer claims its rent and the rent gate refuses. Returns the loss past the Vault claim that the
    /// refusal names. Fails on any other outcome, a payout included
    function _rentClaimWaits() internal returns (uint256 pastVaultClaim) {
        (bool ok, bytes memory ret) = address(meta).call(abi.encodeCall(meta.claimRent, (id, issuer)));
        assertFalse(ok, "the rent claim waits");
        assertEq(ret.length, 4 + 32, "with the gate's error and its one argument");
        assertEq(bytes4(ret), RENT_WAITS, "which is the rent gate's");
        bytes memory args = new bytes(32);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = ret[i + 4];
        }
        pastVaultClaim = abi.decode(args, (uint256));
    }

    function _collect() internal returns (uint256 owed, uint256 paid) {
        owed = meta.tU();
        uint256 before = usdc.balanceOf(feeTo);
        meta.collectManagerFee(feeTo, owed);
        paid = usdc.balanceOf(feeTo) - before;
    }

    /// @dev who redeems everything the vault lets it claim and returns what it received
    function _redeemerClaims(address who) internal returns (uint256 paid) {
        uint256 shares = vault.maxRedeem(who);
        if (shares == 0) return 0;
        uint256 before = usdc.balanceOf(who);
        vm.prank(who);
        vault.redeem(shares, who, who);
        paid = usdc.balanceOf(who) - before;
    }
}
