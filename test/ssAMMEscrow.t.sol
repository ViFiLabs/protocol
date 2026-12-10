// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {FreezableFiat} from "test/utils/FreezableFiat.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice One currency admitted against a rwaFiat that can refuse transfers, with the Guarantor doors reached
/// through the real keeper and PoolManager path
/// @dev The escrow surface is reached by selector and signature, never by type, so this suite compiles and runs
/// against a build that has no escrow: there the exits revert instead of paying the FT leg, and every test that
/// needs the escrow fails.
abstract contract ssAMMEscrowFixture is ForkFixture {
    /// @dev Same shape as IssAMMEscrow.LegEscrowed, declared here so the suite needs no import of the escrow
    /// interface
    event LegEscrowed(address indexed owner, uint256 amount0, uint256 amount1);
    event EscrowClaimed(address indexed owner, uint256 amount0, uint256 amount1);

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant FEE_GAMMA = 1e16;
    uint256 internal constant FEE_ALPHA_BPS = 5_000;
    uint256 internal constant JOIN = 1_000e18;
    uint256 internal constant ROUTE_IN = 1_000e6;
    /// @dev Gas a heavy rwaFiat transfer uses: more than an exit forwards, less than a claim is given
    uint256 internal constant HEAVY_TRANSFER_GAS = ATTEMPT_GAS + 200_000;
    /// @dev The gas a test gives a claim, enough for a heavy transfer
    uint256 internal constant CLAIM_GAS = 3_000_000;

    /// @dev Half an FT leg that, joined twice, carries a reserve past int128 (which v4 cannot pay) and stays inside
    /// uint128. One deposit leg cannot pass int128 itself. The 2^100 margin keeps the payout leg above int128
    /// after the locked row's share is taken off.
    uint256 internal constant OVERSIZE_HALF_FT_LEG = 2 ** 126 + 2 ** 100;
    /// @dev The most gas an exit forwards to a refused transfer; mirrors ssAMMHook.PAYOUT_ATTEMPT_GAS
    uint256 internal constant ATTEMPT_GAS = 500_000;

    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    FreezableFiat internal fiat;
    ssAMMHook internal hook;
    TestSwapper internal router;
    address internal rateSource;
    bytes32 internal id;

    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");

    /// @dev Where the token lives: above every FT address, so the FT is currency0, or below, so it is currency1
    function _fiatAddress() internal pure virtual returns (address);

    function setUp() public virtual override {
        super.setUp();
        rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(metaVifi));

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        deployCodeTo("test/utils/FreezableFiat.sol:FreezableFiat", _fiatAddress());
        fiat = FreezableFiat(_fiatAddress());
        fiat.mint(issuer, 1e30);
        _approvePermit2(issuer, address(fiat));

        // A one-day commitment lock keeps every warp inside the fixture oracle's freshness window.
        hookTau = 1 days;
        id = _admit(_params(_deployHookFor(SSAMM_A)));
        hook = ssAMMHook(address(metaVifi.currency(id).ssammKey.hooks));
    }

    function _params(ssAMMHook h) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: "NGN",
            rwaFiat: address(fiat),
            rateSource: _rateSourceFor("NGN", rateSource),
            issuer: issuer,
            provision: PROVISION / 4,
            premium: PREMIUM,
            buffer: 0.5e18,
            gamma: FEE_GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: FEE_ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(h),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _ftIs0() internal view returns (bool) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        return V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
    }

    function _ft() internal view returns (IERC20) {
        return IERC20(address(metaVifi.currency(id).ft));
    }

    function _ftReserve() internal view returns (uint256) {
        (uint256 r0, uint256 r1) = hook.reserves();
        return _ftIs0() ? r0 : r1;
    }

    function _fiatReserve() internal view returns (uint256) {
        (uint256 r0, uint256 r1) = hook.reserves();
        return _ftIs0() ? r1 : r0;
    }

    /// @dev The hook's ERC-6909 balance of a token in the PoolManager: the reserve plus whatever it holds above it
    function _claims(address token) internal view returns (uint256) {
        return IPoolManager(Addresses.POOL_MANAGER).balanceOf(address(hook), uint256(uint160(token)));
    }

    /// @dev What the hook holds for who, as (ft, fiat). Reverts on a build with no escrow
    function _escrowOf(address who) internal view returns (uint256 ftHeld, uint256 fiatHeld) {
        (bool ok, bytes memory ret) = address(hook).staticcall(abi.encodeWithSignature("escrowOf(address)", who));
        require(ok, "escrowOf missing");
        (uint256 a0, uint256 a1) = abi.decode(ret, (uint256, uint256));
        (ftHeld, fiatHeld) = _ftIs0() ? (a0, a1) : (a1, a0);
    }

    function _escrowTotals() internal view returns (uint256 ftHeld, uint256 fiatHeld) {
        (bool ok, bytes memory ret) = address(hook).staticcall(abi.encodeWithSignature("escrowTotals()"));
        require(ok, "escrowTotals missing");
        (uint256 a0, uint256 a1) = abi.decode(ret, (uint256, uint256));
        (ftHeld, fiatHeld) = _ftIs0() ? (a0, a1) : (a1, a0);
    }

    /// @dev who calls VifiKeeper.claimEscrow. Returns the raw outcome, so a test reads the revert it expects
    function _claimEscrow(address who) internal returns (bool ok, bytes memory ret) {
        vm.prank(who);
        (ok, ret) = address(keeper).call(abi.encodeWithSignature("claimEscrow(bytes32)", id));
    }

    /// @dev A balanced deposit through the keeper: ftAmount FT and the same value of the token
    function _join(address who, uint256 ftAmount) internal returns (uint256 shares) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 fiatAmount = ftAmount / 1e12;
        deal(address(c.ft), who, ftAmount);
        fiat.mint(who, fiatAmount);
        vm.startPrank(who);
        c.ft.approve(address(keeper), ftAmount);
        fiat.approve(address(keeper), fiatAmount);
        shares = keeper.addLiquidity(id, ftAmount, fiatAmount, 1);
        vm.stopPrank();
    }

    /// @dev who moves every active share to pending; the clock is left to the caller
    function _request(address who) internal returns (uint256 shares, uint256 unlockAt) {
        shares = hook.shares(who);
        vm.prank(who);
        unlockAt = keeper.requestRemoveLiquidity(id, shares);
    }

    /// @dev A join and a full request, with the lock run
    function _pendingExit(address who, uint256 ftAmount) internal returns (uint256 shares) {
        _join(who, ftAmount);
        uint256 unlockAt;
        (shares, unlockAt) = _request(who);
        vm.warp(unlockAt);
    }

    /// @dev The slice of both reserves sharesOut burns, as (ft, fiat): what an exit owes
    function _slice(uint256 sharesOut) internal view returns (uint256 ft, uint256 fiatAmount) {
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 supply = hook.totalShares() + hook.totalPending();
        (uint256 a0, uint256 a1) = (Math.mulDiv(r0, sharesOut, supply), Math.mulDiv(r1, sharesOut, supply));
        (ft, fiatAmount) = _ftIs0() ? (a0, a1) : (a1, a0);
    }

    function _remove(address who) internal returns (uint256 ftOut, uint256 fiatOut) {
        vm.prank(who);
        (ftOut, fiatOut) = keeper.removeLiquidity(id, 0, 0);
    }

    function _terminate() internal {
        metaVifi.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(metaVifi.currency(id).terminated, "the currency closed");
    }

    /// @dev USDC to fiat through the VARQ pool and then the ssAMM: the fee accrues rent and the ssAMM hop moves its
    /// reserves
    function _route(uint256 usdcIn) internal {
        address swapper = makeAddr("swapper");
        fundUSDC(swapper, usdcIn);
        vm.startPrank(swapper);
        IERC20(Addresses.USDC).approve(address(router), usdcIn);
        router.usdcToFiat(id, usdcIn, 0, swapper);
        vm.stopPrank();
    }
}

/// @notice A leg the token refuses is held for its Guarantor and the exit still settles: the FT leg lands, the
/// held leg is claimable later, and nothing but the claim reaches it
/// @dev Runs once per leg order, since the ssAMM keeps its legs in the order of the token addresses
abstract contract ssAMMEscrowSuite is ssAMMEscrowFixture {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      removeLiquidity                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A global freeze refuses the fiat leg. The FT leg is paid, the shares are burned and the fiat leg is
    /// held outside the reserves
    function test_removeLiquidity_globalFreeze_paysTheFtLegAndHoldsTheFiatLeg() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        assertGt(expFt, 0, "not vacuous: an FT leg is owed");
        assertGt(expFiat, 0, "not vacuous: a fiat leg is owed");
        (uint256 ftBefore, uint256 fiatBefore) = (_ftReserve(), _fiatReserve());
        uint256 managerFiat = fiat.balanceOf(Addresses.POOL_MANAGER);
        fiat.setFrozen(true);

        vm.expectEmit(true, false, false, true, address(hook));
        emit LegEscrowed(bob, _ftIs0() ? 0 : expFiat, _ftIs0() ? expFiat : 0);
        (uint256 ftOut, uint256 fiatOut) = _remove(bob);

        assertEq(ftOut, expFt, "the FT leg was paid in full");
        assertEq(fiatOut, 0, "the fiat leg was not paid");
        assertEq(_ft().balanceOf(bob), expFt, "bob holds the FT leg");
        assertEq(fiat.balanceOf(bob), 0, "and no fiat");
        (uint256 ftHeld, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(ftHeld, 0, "no FT is held");
        assertEq(fiatHeld, expFiat, "the whole fiat leg is held for bob");
        (ftHeld, fiatHeld) = _escrowTotals();
        assertEq(fiatHeld, expFiat, "and it is the total held");

        assertEq(_ftReserve(), ftBefore - expFt, "the FT leg left the book");
        assertEq(_fiatReserve(), fiatBefore - expFiat, "the held fiat leg left the book too");
        assertEq(_claims(address(fiat)), _fiatReserve() + expFiat, "the pool still holds the claim, above the reserve");
        assertEq(fiat.balanceOf(Addresses.POOL_MANAGER), managerFiat, "the PoolManager still holds the fiat");
        assertEq(hook.pendingShares(bob), 0, "the pending row cleared");
        assertEq(hook.unlockAt(bob), 0, "and its clock");
    }

    /// @dev A blocklisted holder is refused alone: another Guarantor's exit in the same epoch pays both legs
    function test_removeLiquidity_blocklistedHolder_paysTheFtLegAndHoldsTheFiatLeg() public {
        uint256 bobShares = _pendingExit(bob, JOIN);
        _join(carol, JOIN);
        (uint256 carolShares, uint256 unlockAt) = _request(carol);
        vm.warp(unlockAt);
        (uint256 expFt, uint256 expFiat) = _slice(bobShares);
        fiat.setBlocked(bob, true);

        (uint256 ftOut, uint256 fiatOut) = _remove(bob);

        assertEq(ftOut, expFt, "bob is paid the FT leg");
        assertEq(fiatOut, 0, "and not the fiat leg");
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(fiatHeld, expFiat, "which is held for him");

        (uint256 carolFt, uint256 carolFiat) = _slice(carolShares);
        (uint256 gotFt, uint256 gotFiat) = _remove(carol);
        assertEq(gotFt, carolFt, "carol is paid the FT leg");
        assertEq(gotFiat, carolFiat, "and the fiat leg, from the book bob's hold left alone");
        assertGt(gotFiat, 0, "not vacuous");
        assertEq(fiat.balanceOf(carol), carolFiat, "she holds it");
    }

    /// @dev Whatever way the token refuses, the FT leg lands and the fiat leg is held
    function test_fuzz_removeLiquidity_everyRefusalShape_paysTheFtLegAndHoldsTheFiatLeg(uint8 shape, uint256 ftAmount)
        public
    {
        ftAmount = bound(ftAmount, 10e18, 100_000e18);
        fiat.setRefusal(FreezableFiat.Refusal(bound(shape, 0, 3)));
        uint256 shares = _pendingExit(bob, ftAmount);
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);

        vm.prank(bob);
        (uint256 ftOut, uint256 fiatOut) = keeper.removeLiquidity{gas: 5_000_000}(id, 0, 0);

        assertEq(ftOut, expFt, "the FT leg was paid");
        assertEq(fiatOut, 0, "the fiat leg was held");
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(fiatHeld, expFiat, "all of it");
    }

    /// @dev A token that never returns costs the exit what it was forwarded and no more
    function test_removeLiquidity_gasBurningToken_costsTheExitAtMostTheForwardedGas() public {
        _pendingExit(bob, JOIN);
        fiat.setFrozen(true);
        uint256 snapshot = vm.snapshotState();

        fiat.setRefusal(FreezableFiat.Refusal.Revert);
        uint256 gasBefore = gasleft();
        vm.prank(bob);
        keeper.removeLiquidity{gas: 5_000_000}(id, 0, 0);
        uint256 plain = gasBefore - gasleft();

        vm.revertToState(snapshot);
        fiat.setRefusal(FreezableFiat.Refusal.BurnGas);
        gasBefore = gasleft();
        vm.prank(bob);
        (, uint256 fiatOut) = keeper.removeLiquidity{gas: 5_000_000}(id, 0, 0);
        uint256 burning = gasBefore - gasleft();

        assertEq(fiatOut, 0, "the fiat leg was held");
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertGt(fiatHeld, 0, "not vacuous");
        assertLe(burning, plain + ATTEMPT_GAS, "the token cost the exit no more than it was forwarded");
    }

    /// @dev A token that returns a huge reason costs the exit no more than it was forwarded either
    function test_removeLiquidity_revertDataBomb_costsTheExitAtMostTheForwardedGas() public {
        _pendingExit(bob, JOIN);
        fiat.setFrozen(true);
        uint256 snapshot = vm.snapshotState();

        fiat.setRefusal(FreezableFiat.Refusal.Revert);
        uint256 gasBefore = gasleft();
        vm.prank(bob);
        keeper.removeLiquidity{gas: 5_000_000}(id, 0, 0);
        uint256 plain = gasBefore - gasleft();

        vm.revertToState(snapshot);
        fiat.setRefusal(FreezableFiat.Refusal.Bomb);
        fiat.setBombSize(400_000);
        gasBefore = gasleft();
        vm.prank(bob);
        (, uint256 fiatOut) = keeper.removeLiquidity{gas: 5_000_000}(id, 0, 0);
        uint256 bomb = gasBefore - gasleft();

        assertEq(fiatOut, 0, "the fiat leg was held");
        assertLe(bomb, plain + ATTEMPT_GAS, "the bomb cost no more than the forwarded gas");
    }

    /// @dev The floors apply to the owner's whole slice, held or paid: a floor the slice meets passes while the
    /// token refuses, and one it cannot meet reverts
    function test_removeLiquidity_floorsApplyToTheWholeSliceHeldOrPaid() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);

        vm.prank(bob);
        vm.expectRevert(BaseCustomAccounting.TooMuchSlippage.selector);
        keeper.removeLiquidity(id, 0, expFiat + 1);

        vm.prank(bob);
        (uint256 ftOut,) = keeper.removeLiquidity(id, expFt, expFiat);
        assertEq(ftOut, expFt, "a floor the held slice meets passes");
    }

    /// @dev The control: a token that pays holds nothing back, and the escrow stays empty
    function test_removeLiquidity_noRefusal_holdsNothing() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (uint256 expFt, uint256 expFiat) = _slice(shares);

        (uint256 ftOut, uint256 fiatOut) = _remove(bob);

        assertEq(ftOut, expFt, "the FT leg");
        assertEq(fiatOut, expFiat, "and the fiat leg are paid");
        (uint256 ftHeld, uint256 fiatHeld) = _escrowTotals();
        assertEq(ftHeld + fiatHeld, 0, "nothing is held");
        assertEq(_claims(address(fiat)), _fiatReserve(), "the pool holds claims for its reserve alone");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         claimBook                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A terminated book is taken in kind, active and pending shares together. A frozen fiat leg is held
    function test_claimBook_globalFreeze_paysTheFtLegAndHoldsTheFiatLeg() public {
        uint256 shares = _join(bob, JOIN);
        vm.prank(bob);
        keeper.requestRemoveLiquidity(id, shares / 2);
        _terminate();
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);

        vm.prank(bob);
        (uint256 ftOut, uint256 fiatOut) = keeper.claimBook(id);

        assertEq(ftOut, expFt, "the FT leg was paid");
        assertEq(fiatOut, 0, "the fiat leg was not");
        assertEq(_ft().balanceOf(bob), expFt, "bob holds it");
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(fiatHeld, expFiat, "the fiat leg is held for him");
        assertEq(hook.shares(bob) + hook.pendingShares(bob), 0, "both share rows cleared");
        assertEq(hook.totalPending(), 0, "and the pending class");
        assertEq(_claims(address(fiat)), _fiatReserve() + expFiat, "the claim is held above the reserve");
    }

    /// @dev The same through a blocklist, and the held leg is claimable once the holder is cleared
    function test_claimBook_blocklistedHolder_isPaidTheHeldLegOnceCleared() public {
        uint256 shares = _join(bob, JOIN);
        _terminate();
        (, uint256 expFiat) = _slice(shares);
        fiat.setBlocked(bob, true);

        vm.prank(bob);
        keeper.claimBook(id);
        (bool ok,) = _claimEscrow(bob);
        assertFalse(ok, "still blocked, the claim fails");

        fiat.setBlocked(bob, false);
        (ok,) = _claimEscrow(bob);
        assertTrue(ok, "cleared, it pays");
        assertEq(fiat.balanceOf(bob), expFiat, "exactly the leg left behind");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        claimEscrow                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev While the token still refuses, no leg can be paid: the claim reverts by name and every ledger and
    /// balance is as it was
    function test_claimEscrow_whileFrozen_revertsAndLeavesTheEscrowWhole() public {
        _pendingExit(bob, JOIN);
        fiat.setFrozen(true);
        _remove(bob);
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertGt(fiatHeld, 0, "not vacuous");
        uint256 claimsBefore = _claims(address(fiat));
        uint256 managerBefore = fiat.balanceOf(Addresses.POOL_MANAGER);
        (, uint256 totalBefore) = _escrowTotals();

        (bool ok, bytes memory ret) = _claimEscrow(bob);

        assertFalse(ok, "the claim reverts");
        assertEq(bytes4(ret), bytes4(keccak256("ssAMM__EscrowRefused()")), "refused by name");
        (, uint256 fiatAfter) = _escrowOf(bob);
        assertEq(fiatAfter, fiatHeld, "the owner's escrow is as it was");
        (, uint256 totalAfter) = _escrowTotals();
        assertEq(totalAfter, totalBefore, "so is the total");
        assertEq(_claims(address(fiat)), claimsBefore, "so is the pool's claim");
        assertEq(fiat.balanceOf(Addresses.POOL_MANAGER), managerBefore, "and the PoolManager's fiat");
        assertEq(fiat.balanceOf(bob), 0, "bob received nothing");
    }

    /// @dev A token that burns every unit of gas fails the claim inside the gas the caller gave it, and the escrow
    /// is as it was
    function test_claimEscrow_gasBurningToken_failsSafely() public {
        _pendingExit(bob, JOIN);
        fiat.setFrozen(true);
        _remove(bob);
        (, uint256 fiatHeld) = _escrowOf(bob);
        fiat.setRefusal(FreezableFiat.Refusal.BurnGas);

        vm.prank(bob);
        (bool ok,) = address(keeper).call{gas: 3_000_000}(abi.encodeWithSignature("claimEscrow(bytes32)", id));

        assertFalse(ok, "the claim fails");
        (, uint256 fiatAfter) = _escrowOf(bob);
        assertEq(fiatAfter, fiatHeld, "and the escrow is whole");
        fiat.setFrozen(false);
        (ok,) = _claimEscrow(bob);
        assertTrue(ok, "it pays once the token allows it");
    }

    /// @dev Once the freeze lifts the claim pays exactly the leg left behind, and a second claim finds nothing
    function test_claimEscrow_afterTheFreezeLifts_paysTheHeldLegOnce() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);
        _remove(bob);
        (bool ok,) = _claimEscrow(bob);
        assertFalse(ok, "frozen, the claim fails");
        uint256 managerBefore = fiat.balanceOf(Addresses.POOL_MANAGER);
        uint256 reserveBefore = _fiatReserve();
        fiat.setFrozen(false);

        vm.expectEmit(true, false, false, true, address(hook));
        emit EscrowClaimed(bob, _ftIs0() ? 0 : expFiat, _ftIs0() ? expFiat : 0);
        bytes memory ret;
        (ok, ret) = _claimEscrow(bob);

        assertTrue(ok, "the claim pays");
        (uint256 ftOut, uint256 fiatOut) = abi.decode(ret, (uint256, uint256));
        assertEq(ftOut, 0, "no FT leg");
        assertEq(fiatOut, expFiat, "exactly the leg left behind");
        assertEq(fiat.balanceOf(bob), expFiat, "bob holds it");
        assertEq(managerBefore - fiat.balanceOf(Addresses.POOL_MANAGER), expFiat, "the PoolManager released it");
        assertEq(_fiatReserve(), reserveBefore, "the book did not move");
        (uint256 ftHeld, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(ftHeld + fiatHeld, 0, "nothing is held for bob");
        (ftHeld, fiatHeld) = _escrowTotals();
        assertEq(ftHeld + fiatHeld, 0, "or in total");
        assertEq(_claims(address(fiat)), _fiatReserve(), "the pool holds claims for its reserve alone");

        (ok, ret) = _claimEscrow(bob);
        assertFalse(ok, "a second claim reverts");
        assertEq(bytes4(ret), bytes4(keccak256("ssAMM__NothingEscrowed()")), "because nothing is held");
        assertEq(fiat.balanceOf(bob), expFiat, "and pays nothing more");
    }

    /// @dev Each Guarantor claims their own leg and no one else's
    function test_claimEscrow_paysEachOwnerTheirOwnLeg() public {
        uint256 bobShares = _pendingExit(bob, JOIN);
        _join(carol, 3 * JOIN);
        (uint256 carolShares, uint256 unlockAt) = _request(carol);
        vm.warp(unlockAt);
        (, uint256 bobFiat) = _slice(bobShares);
        fiat.setFrozen(true);
        _remove(bob);
        (, uint256 carolFiat) = _slice(carolShares);
        _remove(carol);
        fiat.setFrozen(false);

        (bool ok,) = _claimEscrow(carol);
        assertTrue(ok, "carol claims");
        assertEq(fiat.balanceOf(carol), carolFiat, "her own leg");
        (, uint256 stillBob) = _escrowOf(bob);
        assertEq(stillBob, bobFiat, "bob's is untouched");
        (ok,) = _claimEscrow(bob);
        assertTrue(ok, "bob claims");
        assertEq(fiat.balanceOf(bob), bobFiat, "his own leg");
        assertNotEq(bobFiat, carolFiat, "not vacuous: the two legs differ");
    }

    /// @dev Nothing held for the caller is a refusal, not a zero payment
    function test_claimEscrow_withNothingHeld_reverts() public {
        (bool ok, bytes memory ret) = _claimEscrow(bob);
        assertFalse(ok, "nothing to claim");
        assertEq(bytes4(ret), bytes4(keccak256("ssAMM__NothingEscrowed()")), "refused by name");
    }

    /// @dev The hook admits the keeper alone: the core, the PoolManager and a stranger are refused
    function test_claimEscrow_directOnTheHook_isRefusedForAnyoneButTheKeeper() public {
        _pendingExit(bob, JOIN);
        fiat.setFrozen(true);
        _remove(bob);
        fiat.setFrozen(false);

        address[3] memory callers = [address(metaVifi), Addresses.POOL_MANAGER, bob];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            (bool ok, bytes memory ret) = address(hook).call(abi.encodeWithSignature("claimEscrow(address)", bob));
            assertFalse(ok, "refused");
            assertEq(bytes4(ret), bytes4(keccak256("ssAMM__NotKeeper()")), "as a non-keeper");
        }
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertGt(fiatHeld, 0, "the escrow is untouched");
    }

    /// @dev The keeper's door follows the pause, like every other Guarantor door, and the escrow survives it
    function test_claimEscrow_isRefusedWhilePaused() public {
        _pendingExit(bob, JOIN);
        fiat.setFrozen(true);
        _remove(bob);
        fiat.setFrozen(false);
        metaVifi.pause(false, id, 1 days);
        bytes memory refused = abi.encodeWithSelector(
            bytes4(keccak256("ssAMM__CurrencyPaused(bytes32,uint256)")), id, block.timestamp + 1 days
        );

        (bool ok, bytes memory ret) = _claimEscrow(bob);

        assertFalse(ok, "paused, the claim is refused");
        assertEq(ret, refused, "with the currency's pause error");
        vm.warp(block.timestamp + 1 days);
        (ok,) = _claimEscrow(bob);
        assertTrue(ok, "after the pause the claim pays");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The book stays whole                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A swap after the exit prices and moves the reserves alone: the held leg is the same and is claimed in
    /// full afterwards
    function test_escrow_isOutOfReachOfSwaps() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);
        _remove(bob);
        fiat.setFrozen(false);
        (uint256 ftBefore, uint256 fiatBefore) = (_ftReserve(), _fiatReserve());

        _route(ROUTE_IN);

        assertTrue(_ftReserve() != ftBefore || _fiatReserve() != fiatBefore, "not vacuous: the swap moved the book");
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(fiatHeld, expFiat, "the held leg did not move");
        assertEq(_claims(address(fiat)), _fiatReserve() + expFiat, "the pool still holds it above the reserve");
        (bool ok,) = _claimEscrow(bob);
        assertTrue(ok, "the claim pays");
        assertEq(fiat.balanceOf(bob), expFiat, "exactly what was left behind");
    }

    /// @dev Another Guarantor's exit is priced on the book as it stands, so the held leg takes nothing from it
    function test_escrow_leavesAnotherGuarantorsExitProRata() public {
        uint256 bobShares = _pendingExit(bob, JOIN);
        _join(carol, JOIN);
        (uint256 carolShares, uint256 unlockAt) = _request(carol);
        vm.warp(unlockAt);
        fiat.setFrozen(true);
        _remove(bob);
        fiat.setFrozen(false);
        (uint256 expFt, uint256 expFiat) = _slice(carolShares);
        assertGt(bobShares, 0, "not vacuous");

        (uint256 ftOut, uint256 fiatOut) = _remove(carol);

        assertEq(ftOut, expFt, "carol's FT leg is pro rata on the remaining book");
        assertEq(fiatOut, expFiat, "and her fiat leg");
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertGt(fiatHeld, 0, "bob's leg is still held");
    }

    /// @dev A sweep pays out only what no share and no escrow owns: bob's held leg stays claimable
    function test_sweep_leavesTheEscrowAlone() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);
        _remove(bob);
        fiat.setFrozen(false);
        uint256 donation = 777;
        fiat.mint(address(hook), donation);
        uint256 issuerBefore = fiat.balanceOf(issuer);

        (, uint256 fiatToIssuer) = keeper.sweepssAMM(id);

        assertEq(fiatToIssuer, donation, "the sweep paid the donation and nothing more");
        assertEq(fiat.balanceOf(issuer) - issuerBefore, donation, "to the Issuer");
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(fiatHeld, expFiat, "bob's leg is still held");
        (bool ok,) = _claimEscrow(bob);
        assertTrue(ok, "and claimable");
        assertEq(fiat.balanceOf(bob), expFiat, "in full");
    }

    /// @dev Every Guarantor leaves while the token refuses and the book's last owner is the locked row. The sweep
    /// pays that row out, and every held leg is still claimable after it
    function test_sweep_afterTheLastExit_leavesEveryHeldLegClaimable() public {
        _join(bob, JOIN);
        (, uint256 bobUnlock) = _request(bob);
        (, uint256 issuerUnlock) = _request(issuer);
        vm.warp(bobUnlock > issuerUnlock ? bobUnlock : issuerUnlock);
        fiat.setFrozen(true);
        _remove(bob);
        _remove(issuer);
        (, uint256 bobFiat) = _escrowOf(bob);
        (, uint256 issuerFiat) = _escrowOf(issuer);
        assertGt(bobFiat, 0, "not vacuous: bob's leg is held");
        assertGt(issuerFiat, 0, "and the Issuer's");
        assertEq(hook.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "only the locked row is left");
        fiat.setFrozen(false);

        keeper.sweepssAMM(id);

        (uint256 r0, uint256 r1) = hook.reserves();
        assertEq(r0 + r1, 0, "the locked row's reserves were swept");
        assertEq(_claims(address(fiat)), bobFiat + issuerFiat, "the pool holds the held legs and nothing else");
        (bool ok,) = _claimEscrow(bob);
        assertTrue(ok, "bob claims after the sweep");
        (ok,) = _claimEscrow(issuer);
        assertTrue(ok, "and the Issuer");
        assertEq(fiat.balanceOf(bob), bobFiat, "bob is paid his leg");
        assertEq(_claims(address(fiat)), 0, "and the pool holds nothing once both are paid");
    }

    /// @dev A one-leg exit does not touch the locked row, so both legs stay above zero: every Guarantor leaves
    /// while the token refuses and the book still prices
    function test_removeLiquidity_oneLegExit_leavesBothBookLegsAboveZero() public {
        _join(bob, JOIN);
        (, uint256 bobUnlock) = _request(bob);
        (, uint256 issuerUnlock) = _request(issuer);
        vm.warp(bobUnlock > issuerUnlock ? bobUnlock : issuerUnlock);
        fiat.setFrozen(true);

        _remove(bob);
        _remove(issuer);

        assertGt(_ftReserve(), 0, "the FT leg is above zero");
        assertGt(_fiatReserve(), 0, "so is the fiat leg");
        assertEq(hook.shares(address(0)), SSAMM_MINIMUM_LIQUIDITY, "the locked row holds");
        assertEq(hook.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "and it is the last owner");
    }

    /// @dev Any mix of joiners leaves both legs at least a wei after every other Guarantor has left while the
    /// token refuses: the floor division keeps the locked row's slice
    function test_fuzz_removeLiquidity_oneLegExit_leavesBothBookLegsAboveZero(uint256 ftAmount) public {
        ftAmount = bound(ftAmount, 10e18, 100_000e18);
        _join(bob, ftAmount);
        (, uint256 bobUnlock) = _request(bob);
        (, uint256 issuerUnlock) = _request(issuer);
        vm.warp(bobUnlock > issuerUnlock ? bobUnlock : issuerUnlock);
        fiat.setFrozen(true);

        _remove(bob);
        _remove(issuer);

        assertGt(_ftReserve(), 0, "the FT leg is above zero");
        assertGt(_fiatReserve(), 0, "so is the fiat leg");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Settled once, paid once                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Shares and rent settle at the exit and never again: the claim moves neither, and a second exit or
    /// claim finds nothing
    function test_exit_settlesSharesAndRentOnce() public {
        uint256 shares = _join(bob, JOIN);
        _route(ROUTE_IN);
        vm.prank(bob);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);
        uint256 earned = hook.claimableRent(bob);
        assertGt(earned, 0, "not vacuous: rent accrued");
        (, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);

        _remove(bob);
        assertEq(hook.claimableRent(bob), earned, "the exit left the rent as it was");
        vm.prank(bob);
        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        keeper.removeLiquidity(id, 0, 0);

        fiat.setFrozen(false);
        (bool ok,) = _claimEscrow(bob);
        assertTrue(ok, "the claim pays");
        assertEq(hook.claimableRent(bob), earned, "the claim did not move the rent");
        assertEq(metaVifi.claimRent(id, bob), earned, "which pays once, through the core");
        assertEq(hook.claimableRent(bob), 0, "and not again");
        assertEq(fiat.balanceOf(bob), expFiat, "the claim paid the leg left behind, once");
        assertEq(hook.shares(bob) + hook.pendingShares(bob), 0, "no share is left to claim a slice again");
        (ok,) = _claimEscrow(bob);
        assertFalse(ok, "a second claim pays nothing");
    }

    /// @dev After a one-leg exit there is no share left to claim a second slice of the book once it terminates
    function test_claimBook_afterAHeldExit_findsNoShares() public {
        _pendingExit(bob, JOIN);
        fiat.setFrozen(true);
        _remove(bob);
        _terminate();

        vm.prank(bob);
        vm.expectRevert(Errors.ssAMM__InsufficientShares.selector);
        keeper.claimBook(id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Hostile callbacks                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A token that calls back into the keeper, the hook, the core or the PoolManager from inside its
    /// transfer reaches none of them, and the exit pays in full
    function test_removeLiquidity_reentryFromTheToken_reachesNothing() public {
        bytes[5] memory attempts = [
            abi.encodeWithSignature("removeLiquidity(bytes32,uint256,uint256)", id, 0, 0),
            abi.encodeWithSignature("claimEscrow(bytes32)", id),
            abi.encodeWithSignature("claimEscrow(address)", bob),
            abi.encodeWithSignature("claimBook(bytes32,address)", id, bob),
            abi.encodeWithSignature("unlock(bytes)", bytes(""))
        ];
        address[5] memory targets =
            [address(keeper), address(keeper), address(hook), address(metaVifi), Addresses.POOL_MANAGER];
        for (uint256 i = 0; i < attempts.length; i++) {
            uint256 snapshot = vm.snapshotState();
            uint256 shares = _pendingExit(bob, JOIN);
            (uint256 expFt, uint256 expFiat) = _slice(shares);
            fiat.setFrozen(true);
            fiat.armReentry(targets[i], attempts[i]);

            (uint256 ftOut, uint256 fiatOut) = _remove(bob);

            assertFalse(fiat.reentrySucceeded(), "the callback reached nothing");
            assertEq(ftOut, expFt, "the FT leg was paid");
            assertEq(fiatOut, 0, "the refused fiat leg was held");
            (, uint256 fiatHeld) = _escrowOf(bob);
            assertEq(fiatHeld, expFiat, "all of it");
            vm.revertToState(snapshot);
        }
    }

    /// @dev Pins the one thing a token can still do to its own pool: opening a debt against the lock that no one
    /// can settle. The lock cannot close, so the exit reverts, held leg or not
    function test_removeLiquidity_aTokenThatTakesAgainstTheOpenLock_stillBlocksTheExit() public {
        _pendingExit(bob, JOIN);
        fiat.armReentry(
            Addresses.POOL_MANAGER,
            abi.encodeWithSignature("take(address,address,uint256)", address(fiat), address(fiat), 1)
        );

        vm.prank(bob);
        vm.expectRevert(IPoolManager.CurrencyNotSettled.selector);
        keeper.removeLiquidity(id, 0, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             Held FT leg, both legs, partial claim          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Makes the FT refuse its transfer of amount to who, the way a custody shortfall would. The FT token
    /// itself has no transfer restriction
    function _refuseFtTo(address who, uint256 amount) internal {
        vm.mockCallRevert(address(_ft()), abi.encodeWithSelector(IERC20.transfer.selector, who, amount), "ft refused");
    }

    /// @dev What an owner's held legs read as in key order, for the claim event
    function _inKeyOrder(uint256 ftAmount, uint256 fiatAmount) internal view returns (uint256 a0, uint256 a1) {
        (a0, a1) = _ftIs0() ? (ftAmount, fiatAmount) : (fiatAmount, ftAmount);
    }

    /// @dev A refused FT leg is held and the fiat leg is paid, the mirror of the frozen-fiat exit
    function test_removeLiquidity_refusedFtLeg_paysTheFiatLegAndHoldsTheFtLeg() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        assertGt(expFt, 0, "not vacuous: an FT leg is owed");
        _refuseFtTo(bob, expFt);

        (uint256 ftOut, uint256 fiatOut) = _remove(bob);

        assertEq(ftOut, 0, "the FT leg was not paid");
        assertEq(fiatOut, expFiat, "the fiat leg was paid in full");
        assertEq(fiat.balanceOf(bob), expFiat, "bob holds the fiat leg");
        (uint256 ftHeld, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(ftHeld, expFt, "the whole FT leg is held for bob");
        assertEq(fiatHeld, 0, "no fiat is held");
        assertEq(_claims(address(_ft())), _ftReserve() + expFt, "the pool keeps the FT claim above the reserve");
        assertEq(hook.pendingShares(bob), 0, "the pending row cleared");
    }

    /// @dev Both legs refused: nothing is paid, both are held, a sweep leaves them, and a claim pays both once the
    /// refusals end
    function test_removeLiquidity_bothLegsRefused_holdsBothAndTheSweepLeavesThem() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);
        _refuseFtTo(bob, expFt);

        (uint256 ftOut, uint256 fiatOut) = _remove(bob);

        assertEq(ftOut + fiatOut, 0, "nothing was paid");
        (uint256 ftHeld, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(ftHeld, expFt, "the FT leg is held");
        assertEq(fiatHeld, expFiat, "and the fiat leg");
        assertEq(_claims(address(_ft())), _ftReserve() + expFt, "the FT claim sits above the reserve");
        assertEq(_claims(address(fiat)), _fiatReserve() + expFiat, "and the fiat claim");
        (bool ok, bytes memory ret) = _claimEscrow(bob);
        assertFalse(ok, "a claim while both are refused reverts");
        assertEq(bytes4(ret), bytes4(keccak256("ssAMM__EscrowRefused()")), "by name");

        fiat.setFrozen(false);
        vm.clearMockedCalls();
        keeper.sweepssAMM(id);
        assertEq(_claims(address(_ft())), _ftReserve() + expFt, "the sweep left the FT leg");
        assertEq(_claims(address(fiat)), _fiatReserve() + expFiat, "and the fiat leg");

        (ok,) = _claimEscrow(bob);
        assertTrue(ok, "the claim pays");
        assertEq(_ft().balanceOf(bob), expFt, "the FT leg arrived");
        assertEq(fiat.balanceOf(bob), expFiat, "and the fiat leg");
        assertEq(_claims(address(_ft())), _ftReserve(), "the pool holds claims for its FT reserve alone");
        assertEq(_claims(address(fiat)), _fiatReserve(), "and its fiat reserve alone");
        (ftHeld, fiatHeld) = _escrowTotals();
        assertEq(ftHeld + fiatHeld, 0, "nothing is held");
    }

    /// @dev Two held exits add up in the escrow, and one claim pays the sum
    function test_removeLiquidity_twoHeldExits_addUpInTheEscrow() public {
        uint256 first = _pendingExit(bob, JOIN);
        (, uint256 expFirst) = _slice(first);
        fiat.setFrozen(true);
        _remove(bob);
        fiat.setFrozen(false);
        uint256 second = _pendingExit(bob, 2 * JOIN);
        (, uint256 expSecond) = _slice(second);
        fiat.setFrozen(true);
        _remove(bob);

        (, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(fiatHeld, expFirst + expSecond, "the second exit added to the first");
        (, uint256 fiatTotal) = _escrowTotals();
        assertEq(fiatTotal, expFirst + expSecond, "and so did the total");

        fiat.setFrozen(false);
        (bool ok,) = _claimEscrow(bob);
        assertTrue(ok, "the claim pays");
        assertEq(fiat.balanceOf(bob), expFirst + expSecond, "the sum, once");
        assertEq(_claims(address(fiat)), _fiatReserve(), "the pool holds claims for its reserve alone");
    }

    /// @dev The FT leg is payable while the fiat leg is still frozen: the claim pays the FT leg, keeps the fiat leg
    /// held, and a later claim pays the fiat leg with nothing paid twice
    function test_claimEscrow_ftPayableFiatFrozen_paysTheFtLegAndKeepsTheFiatLeg() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);
        _refuseFtTo(bob, expFt);
        _remove(bob);
        vm.clearMockedCalls();

        (uint256 e0, uint256 e1) = _inKeyOrder(expFt, 0);
        vm.expectEmit(true, false, false, true, address(hook));
        emit EscrowClaimed(bob, e0, e1);
        (bool ok, bytes memory ret) = _claimEscrow(bob);

        assertTrue(ok, "the claim does not revert");
        (uint256 ftOut, uint256 fiatOut) = abi.decode(ret, (uint256, uint256));
        assertEq(ftOut, expFt, "it reports the FT leg paid");
        assertEq(fiatOut, 0, "and no fiat");
        assertEq(_ft().balanceOf(bob), expFt, "bob holds the FT leg");
        (uint256 ftHeld, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(ftHeld, 0, "no FT is held");
        assertEq(fiatHeld, expFiat, "the fiat leg stays held");
        (ftHeld, fiatHeld) = _escrowTotals();
        assertEq(ftHeld, 0, "no FT is held in total");
        assertEq(fiatHeld, expFiat, "and the fiat total is the same leg");
        assertEq(_claims(address(_ft())), _ftReserve(), "the FT claim equals its reserve");
        assertEq(_claims(address(fiat)), _fiatReserve() + expFiat, "the fiat claim is the reserve plus the held leg");
        assertEq(
            fiat.balanceOf(Addresses.POOL_MANAGER),
            _fiatReserve() + expFiat,
            "the PoolManager's fiat backs the held leg"
        );

        (ok, ret) = _claimEscrow(bob);
        assertFalse(ok, "a second claim while the fiat is frozen reverts");
        assertEq(bytes4(ret), bytes4(keccak256("ssAMM__EscrowRefused()")), "by name");
        assertEq(_ft().balanceOf(bob), expFt, "the FT leg is not paid twice");

        fiat.setFrozen(false);
        (ok, ret) = _claimEscrow(bob);
        assertTrue(ok, "the claim pays once the freeze lifts");
        (ftOut, fiatOut) = abi.decode(ret, (uint256, uint256));
        assertEq(ftOut, 0, "no FT is left to pay");
        assertEq(fiatOut, expFiat, "the fiat leg is paid");
        assertEq(_ft().balanceOf(bob), expFt, "bob's FT is unchanged");
        assertEq(fiat.balanceOf(bob), expFiat, "bob holds the fiat leg");
        assertEq(_claims(address(fiat)), _fiatReserve(), "the pool holds claims for its reserve alone");
        assertEq(
            fiat.balanceOf(Addresses.POOL_MANAGER), _fiatReserve(), "and the PoolManager's fiat is the reserve alone"
        );
        (ftHeld, fiatHeld) = _escrowTotals();
        assertEq(ftHeld + fiatHeld, 0, "nothing is held");
        (ok, ret) = _claimEscrow(bob);
        assertFalse(ok, "a further claim reverts");
        assertEq(bytes4(ret), bytes4(keccak256("ssAMM__NothingEscrowed()")), "because nothing is held");
    }

    /// @dev The mirror: the fiat leg is payable while the FT leg is still refused
    function test_claimEscrow_fiatPayableFtRefused_paysTheFiatLegAndKeepsTheFtLeg() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        fiat.setFrozen(true);
        _refuseFtTo(bob, expFt);
        _remove(bob);
        fiat.setFrozen(false);

        (bool ok, bytes memory ret) = _claimEscrow(bob);

        assertTrue(ok, "the claim does not revert");
        (uint256 ftOut, uint256 fiatOut) = abi.decode(ret, (uint256, uint256));
        assertEq(ftOut, 0, "no FT was paid");
        assertEq(fiatOut, expFiat, "the fiat leg was");
        (uint256 ftHeld, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(ftHeld, expFt, "the FT leg stays held");
        assertEq(fiatHeld, 0, "the fiat leg is gone from the escrow");
        assertEq(_claims(address(_ft())), _ftReserve() + expFt, "the FT claim is the reserve plus the held leg");
        assertEq(_claims(address(fiat)), _fiatReserve(), "the fiat claim equals its reserve");
        assertEq(
            fiat.balanceOf(Addresses.POOL_MANAGER), _fiatReserve(), "and the PoolManager's fiat is the reserve alone"
        );

        vm.clearMockedCalls();
        (ok, ret) = _claimEscrow(bob);
        assertTrue(ok, "the claim pays the FT leg once it is accepted");
        (ftOut, fiatOut) = abi.decode(ret, (uint256, uint256));
        assertEq(ftOut, expFt, "the FT leg");
        assertEq(fiatOut, 0, "and no fiat twice");
        assertEq(fiat.balanceOf(bob), expFiat, "bob's fiat is unchanged");
        assertEq(_ft().balanceOf(bob), expFt, "bob holds the FT leg");
        (ftHeld, fiatHeld) = _escrowTotals();
        assertEq(ftHeld + fiatHeld, 0, "nothing is held");
    }

    /// @dev A leg past int128 cannot be paid through v4, so each exit door refuses it before it touches a share or
    /// a reserve. The suite runs once per leg order, so the guard of each leg is pinned
    function test_exitDoors_ftLegPastInt128_revertWithTheBookIntact() public {
        uint256 minted = _join(bob, OVERSIZE_HALF_FT_LEG);
        minted += _join(bob, OVERSIZE_HALF_FT_LEG);
        (uint256 r0, uint256 r1) = hook.reserves();

        (, uint256 unlockAt) = _request(bob);
        vm.warp(unlockAt);
        vm.prank(bob);
        vm.expectRevert(SafeCast.SafeCastOverflow.selector);
        keeper.removeLiquidity(id, 0, 0);

        _terminate();
        vm.prank(bob);
        vm.expectRevert(SafeCast.SafeCastOverflow.selector);
        keeper.claimBook(id);

        (uint256 a0, uint256 a1) = hook.reserves();
        assertEq(a0, r0, "reserve0 untouched");
        assertEq(a1, r1, "reserve1 untouched");
        assertEq(hook.pendingShares(bob), minted, "the shares stay pending with their owner");
        (uint256 ftHeld, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(ftHeld + fiatHeld, 0, "nothing was held in place of the leg");
    }

    /// @dev A transfer that needs more gas than an exit forwards is held by the exit and paid by the claim, which
    /// forwards all the gas it is given
    function test_claimEscrow_transferNeedingMoreThanTheExitGas_isHeldByTheExitAndPaid() public {
        uint256 shares = _pendingExit(bob, JOIN);
        (uint256 expFt, uint256 expFiat) = _slice(shares);
        fiat.setTransferGas(HEAVY_TRANSFER_GAS);

        (uint256 ftOut, uint256 fiatOut) = _remove(bob);

        assertEq(ftOut, expFt, "the exit paid the FT leg");
        assertEq(fiatOut, 0, "and could not pay the heavy fiat leg inside its gas");
        (, uint256 fiatHeld) = _escrowOf(bob);
        assertEq(fiatHeld, expFiat, "so it holds the leg");

        vm.prank(bob);
        (bool ok, bytes memory ret) =
            address(keeper).call{gas: CLAIM_GAS}(abi.encodeWithSignature("claimEscrow(bytes32)", id));

        assertTrue(ok, "the claim pays it");
        (, fiatOut) = abi.decode(ret, (uint256, uint256));
        assertEq(fiatOut, expFiat, "the whole leg");
        assertEq(fiat.balanceOf(bob), expFiat, "bob holds it");
        (uint256 ftHeld, uint256 fiatHeldAfter) = _escrowTotals();
        assertEq(ftHeld + fiatHeldAfter, 0, "nothing is held");
    }

    /// @dev A token that calls back from inside the claim transfer reaches nothing, and the claim pays
    function test_claimEscrow_reentryFromTheToken_reachesNothing() public {
        bytes[6] memory attempts = [
            abi.encodeWithSignature("sweepssAMM(bytes32)", id),
            abi.encodeWithSignature("claimEscrow(bytes32)", id),
            abi.encodeWithSignature("sweep(address,address)", address(fiat), address(fiat)),
            abi.encodeWithSignature("sweepssAMM(bytes32)", id),
            abi.encodeWithSignature("claimEscrow(address)", bob),
            abi.encodeWithSignature("unlock(bytes)", bytes(""))
        ];
        address[6] memory targets =
            [address(keeper), address(keeper), address(hook), address(metaVifi), address(hook), Addresses.POOL_MANAGER];
        for (uint256 i = 0; i < attempts.length; i++) {
            uint256 snapshot = vm.snapshotState();
            uint256 shares = _pendingExit(bob, JOIN);
            (, uint256 expFiat) = _slice(shares);
            fiat.setFrozen(true);
            _remove(bob);
            fiat.setFrozen(false);
            fiat.armReentry(targets[i], attempts[i]);

            (bool ok,) = _claimEscrow(bob);

            assertTrue(ok, "the claim pays");
            assertFalse(fiat.reentrySucceeded(), "the callback reached nothing");
            assertEq(fiat.balanceOf(bob), expFiat, "bob is paid once");
            assertEq(_claims(address(fiat)), _fiatReserve(), "the pool holds claims for its reserve alone");
            vm.revertToState(snapshot);
        }
    }
}

/// @notice The ssAMM suite with the FT as currency0
contract ssAMMEscrowFtFirstTest is ssAMMEscrowSuite {
    function _fiatAddress() internal pure override returns (address) {
        return address(type(uint160).max);
    }
}

/// @notice The ssAMM suite with the FT as currency1
contract ssAMMEscrowFiatFirstTest is ssAMMEscrowSuite {
    function _fiatAddress() internal pure override returns (address) {
        return address(uint160(0xF1A7));
    }
}
