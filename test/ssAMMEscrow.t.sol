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
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";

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
    /// @dev The most gas an exit forwards to a refused transfer; mirrors ssAMMHook.PAYOUT_ATTEMPT_GAS
    uint256 internal constant ATTEMPT_GAS = 500_000;

    MetaVifi internal core;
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
        core = _deployGovernedCore(RR_MAX);
        core.setVault(lp);
        factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(core));

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), GENESIS_FLOAT);
        core.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        deployCodeTo("test/utils/FreezableFiat.sol:FreezableFiat", _fiatAddress());
        fiat = FreezableFiat(_fiatAddress());
        fiat.mint(issuer, 1e30);
        _approvePermit2(issuer, address(fiat));

        // A one-day commitment lock keeps every warp inside the fixture oracle's freshness window.
        hookTau = 1 days;
        id = _admit(_params(_deployHookFor(SSAMM_A)));
        hook = ssAMMHook(address(core.currency(id).ssammKey.hooks));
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
        DataTypes.Currency memory c = core.currency(id);
        return V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
    }

    function _ft() internal view returns (IERC20) {
        return IERC20(address(core.currency(id).ft));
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
        DataTypes.Currency memory c = core.currency(id);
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
        core.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(core.currency(id).terminated, "the currency closed");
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

    /// @dev While the token still refuses, the claim reverts with the token's wrapped error and every ledger and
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
        assertEq(bytes4(ret), CustomRevert.WrappedError.selector, "with the token's error, wrapped");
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

        address[3] memory callers = [address(core), Addresses.POOL_MANAGER, bob];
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
        core.pause(false, id, 1 days);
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
        vm.expectRevert(ssAMMHook.InsufficientShares.selector);
        keeper.removeLiquidity(id, 0, 0);

        fiat.setFrozen(false);
        (bool ok,) = _claimEscrow(bob);
        assertTrue(ok, "the claim pays");
        assertEq(hook.claimableRent(bob), earned, "the claim did not move the rent");
        assertEq(core.claimRent(id, bob), earned, "which pays once, through the core");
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
        vm.expectRevert(ssAMMHook.InsufficientShares.selector);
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
            [address(keeper), address(keeper), address(hook), address(core), Addresses.POOL_MANAGER];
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
