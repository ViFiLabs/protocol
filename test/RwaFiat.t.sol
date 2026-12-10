// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

interface IERC20Decimals {
    function decimals() external view returns (uint8);
}

/// @notice The rules the code assumes of every rwaFiat token, checked on cNGN, the only rwaFiat
/// set for Base mainnet.
/// @dev The ssAMM book records the amount it asks for. It never compares balances before and after.
/// A token that takes a fee, burns on transfer or rebases would leave the book out of step with
/// what the PoolManager holds. These tests read the real cNGN code on the pinned fork.
contract RwaFiatTest is ForkFixture {
    IERC20 internal constant FIAT = IERC20(Addresses.CNGN);

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    /// @dev No fee and no burn: the receiver gets the whole amount and the supply does not move.
    function test_fuzz_transfer_deliversTheFullAmount(uint256 amount) public {
        amount = bound(amount, 1, 1e24);
        fundCNGN(alice, amount);
        uint256 supply = FIAT.totalSupply();

        vm.prank(alice);
        assertTrue(FIAT.transfer(bob, amount));

        assertEq(FIAT.balanceOf(alice), 0, "the sender paid the whole amount");
        assertEq(FIAT.balanceOf(bob), amount, "the receiver got the whole amount");
        assertEq(FIAT.totalSupply(), supply, "nothing was burned");
    }

    /// @dev The same through an allowance, which is how the keeper and the PoolManager pull it.
    function test_fuzz_transferFrom_deliversTheFullAmount(uint256 amount) public {
        amount = bound(amount, 1, 1e24);
        fundCNGN(alice, amount);
        uint256 supply = FIAT.totalSupply();

        vm.prank(alice);
        FIAT.approve(address(this), amount);
        assertTrue(FIAT.transferFrom(alice, bob, amount));

        assertEq(FIAT.balanceOf(alice), 0, "the owner paid the whole amount");
        assertEq(FIAT.balanceOf(bob), amount, "the receiver got the whole amount");
        assertEq(FIAT.totalSupply(), supply, "nothing was burned");
    }

    /// @dev No rebase: a year and a million blocks change no balance and not the supply.
    function test_balances_doNotRebase() public {
        fundCNGN(alice, 1_000e6);
        uint256 supply = FIAT.totalSupply();

        vm.warp(block.timestamp + 365 days);
        vm.roll(block.number + 1_000_000);

        assertEq(FIAT.balanceOf(alice), 1_000e6, "the balance is where it was");
        assertEq(FIAT.totalSupply(), supply, "and so is the supply");
    }

    /// @dev The factory refuses more than 18 decimals (`ssAMM__UnsupportedDecimals`).
    function test_decimals_areAtMost18() public view {
        assertLe(IERC20Decimals(Addresses.CNGN).decimals(), 18);
    }
}

/// @notice A 6-decimal ERC-20 that breaks the two rules the code assumes away: it can take a fee on
/// every transfer between holders, and it can shrink one holder's balance as a negative rebase does.
contract MisbehavingFiat is ERC20 {
    uint256 public feeBps;

    constructor() ERC20("Misbehaving fiat", "mFIAT") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function setFeeBps(uint256 bps) external {
        feeBps = bps;
    }

    /// @dev Burns `bps` of `holder`'s balance with no transfer, the way a negative rebase does.
    function shrink(address holder, uint256 bps) external {
        _burn(holder, balanceOf(holder) * bps / 10_000);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0) && feeBps != 0) {
            uint256 fee = value * feeBps / 10_000;
            super._update(from, address(0), fee);
            value -= fee;
        }
        super._update(from, to, value);
    }
}

/// @notice What the Guarantor book does when its rwaFiat token breaks the rules in
/// `RwaFiatTest`, driven through the real keeper and PoolManager path.
/// @dev The tests pin that the book pays out no fiat that it does not hold. With a fee on
/// transfer, the core receives less than it must pay the book, so the deposit and the genesis seed
/// revert. After a negative rebase, custody is under the ledger, and the exit that needs the
/// missing fiat reverts and stays blocked. A later change that breaks these tests changes that
/// result. Each failing test has a control that passes with a well-behaved token.
contract RwaFiatAdversarialTest is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant FEE_GAMMA = 1e16;
    uint256 internal constant FEE_ALPHA_BPS = 5_000;
    uint256 internal constant JOIN = 1_000e18;

    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    MisbehavingFiat internal fiat;
    address internal rateSource;
    address internal bob = makeAddr("bob");

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        metaVifi = _deployGovernedCore(RR_MAX);
        metaVifi.setVault(lp);
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), GENESIS_FLOAT);
        metaVifi.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        // The Issuer holds the mock and has approved Permit2, as `_deployKeeper` does for cNGN.
        fiat = new MisbehavingFiat();
        fiat.mint(issuer, 1e30);
        _approvePermit2(issuer, address(fiat));
    }

    /// @dev A token that takes a fee from the first transfer cannot seed a currency: the core
    /// receives less than it must pay the book, so the genesis call reverts.
    function test_createCurrency_revertsForAFeeOnTransferRwaFiat() public {
        fiat.setFeeBps(100);
        ViFiFactory.CurrencyParams memory p = _params(_deployHookFor(SSAMM_A));
        VifiKeeper.IssuerPermit memory permit = _seedPermit(p, type(uint256).max, type(uint256).max);

        vm.expectPartialRevert(IERC20Errors.ERC20InsufficientBalance.selector);
        keeper.createCurrency(p, permit);
    }

    /// @dev The control: with no fee the same genesis call books the seed.
    function test_createCurrency_acceptsAWellBehavedRwaFiat() public {
        bytes32 id = _admit();

        assertGt(_fiatReserve(id), 0, "the book holds the seed");
        assertEq(fiat.balanceOf(Addresses.POOL_MANAGER), _fiatReserve(id), "and custody matches it");
    }

    /// @dev The token starts taking a fee after admission, as an upgradeable token could. The core
    /// receives less than it must pay the book, so the deposit reverts and nothing is booked.
    function test_addLiquidity_revertsWhenTheRwaFiatStartsTakingAFee() public {
        bytes32 id = _admit();
        uint256 bookBefore = _fiatReserve(id);
        fiat.setFeeBps(100);
        uint256 fiatAmount = _fundJoin(id, bob, JOIN);

        vm.prank(bob);
        vm.expectPartialRevert(IERC20Errors.ERC20InsufficientBalance.selector);
        keeper.addLiquidity(id, JOIN, fiatAmount, 1);

        assertEq(_fiatReserve(id), bookBefore, "the book did not move");
    }

    /// @dev The control: with no fee the same deposit books exactly what bob paid.
    function test_addLiquidity_booksAWellBehavedRwaFiat() public {
        bytes32 id = _admit();
        uint256 bookBefore = _fiatReserve(id);
        uint256 fiatAmount = _fundJoin(id, bob, JOIN);

        vm.prank(bob);
        keeper.addLiquidity(id, JOIN, fiatAmount, 1);

        assertEq(_fiatReserve(id) - bookBefore, fiatAmount, "the book took what bob paid");
        assertEq(fiat.balanceOf(Addresses.POOL_MANAGER), _fiatReserve(id), "and custody matches it");
    }

    /// @dev A negative rebase of the PoolManager's balance leaves custody under the ledger. The Issuer's exit of
    /// the whole book needs the missing fiat, and the PoolManager's transfer reverts. The exit still pays the FT
    /// leg and holds the fiat leg it cannot cover, and the claim reverts by name until custody is whole again.
    function test_removeLiquidity_holdsTheFiatLegWhenARebaseLeavesTheCustodyShort() public {
        bytes32 id = _admit();
        _requestIssuerExit(id);
        uint256 custody = fiat.balanceOf(Addresses.POOL_MANAGER);
        fiat.shrink(Addresses.POOL_MANAGER, 1_000);
        assertLt(fiat.balanceOf(Addresses.POOL_MANAGER), _fiatReserve(id), "custody is under the ledger");

        vm.prank(issuer);
        (uint256 ftOut, uint256 fiatOut) = keeper.removeLiquidity(id, 0, 0);
        assertGt(ftOut, 0, "the exit paid the FT leg");
        assertEq(fiatOut, 0, "and held the fiat leg");
        (uint256 held0, uint256 held1) = _ssamm(id).escrowOf(issuer);
        assertGt(held0 + held1, 0, "which is held for the Issuer");

        vm.prank(issuer);
        vm.expectRevert(Errors.ssAMM__EscrowRefused.selector);
        keeper.claimEscrow(id);

        fiat.mint(Addresses.POOL_MANAGER, custody - fiat.balanceOf(Addresses.POOL_MANAGER));
        vm.prank(issuer);
        (, uint256 claimed) = keeper.claimEscrow(id);
        assertEq(claimed, held0 + held1, "once custody is whole the claim pays the held leg");
    }

    /// @dev The control: with no rebase the same exit pays the whole fiat leg.
    function test_removeLiquidity_paysInFullWhenTheRwaFiatBehaves() public {
        bytes32 id = _admit();
        uint256 bookBefore = _fiatReserve(id);
        _requestIssuerExit(id);

        vm.prank(issuer);
        (, uint256 fiatOut) = keeper.removeLiquidity(id, 0, 0);

        assertGt(fiatOut, 0, "the exit paid fiat");
        assertEq(bookBefore - _fiatReserve(id), fiatOut, "the book gave up what was paid");
    }

    /// @dev The Issuer asks to leave with every genesis share and waits out `tau`.
    function _requestIssuerExit(bytes32 id) internal {
        uint256 shares = _ssamm(id).shares(issuer);
        assertGt(shares, 0, "genesis seeded the book to the Issuer");
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);
    }

    function _admit() internal returns (bytes32) {
        return _admit(_params(_deployHookFor(SSAMM_A)));
    }

    function _params(ssAMMHook hook) internal returns (ViFiFactory.CurrencyParams memory) {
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
            ssammHook: address(hook),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: 60
        });
    }

    /// @dev Gives `who` a balanced deposit: `ftAmount` FT and the same value of the mock fiat.
    function _fundJoin(bytes32 id, address who, uint256 ftAmount) internal returns (uint256 fiatAmount) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        fiatAmount = ftAmount / 1e12;
        deal(address(c.ft), who, ftAmount);
        fiat.mint(who, fiatAmount);
        vm.startPrank(who);
        c.ft.approve(address(keeper), ftAmount);
        fiat.approve(address(keeper), fiatAmount);
        vm.stopPrank();
    }

    function _ssamm(bytes32 id) internal view returns (ssAMMHook) {
        return ssAMMHook(address(metaVifi.currency(id).ssammKey.hooks));
    }

    /// @dev The fiat leg of the hook's reserve ledger.
    function _fiatReserve(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        (uint256 r0, uint256 r1) = _ssamm(id).reserves();
        return V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft) ? r1 : r0;
    }
}
