// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {SsammSwapper} from "test/SsammSwapper.sol";
import {CoreCaller} from "test/TestSwapper.sol";

/// @notice The bound of Cyfrin #48 on the Base fork: after a close, the ownerless row of the ssAMM, the first 1,000
/// shares that belong to no owner, holds vFiat that the sweep parks in the closed currency's `zF`, and that vFiat is
/// worth 0 raw USDC at the locked rate, whatever rate the oracle admits and however the pool was skewed
/// @dev Every close here is the real one: a Guardian co-sign and the Curator's declaration, the Issuer taking its
/// book in kind, and the keeper's sweep. The skew is real trading: rwaFiat sold into the pool, or vFiat expanded
/// through VARQ and sold into it. The value is read with the formula the holders' claim uses, `claimFiat`: the
/// vFiat amount over the locked rate, rounded down to a raw USDC unit
contract ssAMMOwnerlessRowTest is ForkFixture {
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    // The premium of the pinned NGN rate, 5% of it
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant PREMIUM_DIVISOR = 20;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant EXPAND_USDC = 60_000e6;
    uint256 internal constant BPS = 10_000;
    // The deepest skew the fuzz asks for, as a share of the pool reserve on the leg sold into it, so up to five times that reserve
    uint256 internal constant MAX_SKEW_BPS = 50_000;
    // The admitted rates are 1e18 < rate < 100000e18 WAD
    uint256 internal constant RATE_FLOOR = 1e18;
    uint256 internal constant RATE_CEILING = 100_000e18;
    // The low end of the range, where the row's value is closest to a raw unit
    uint256 internal constant LOW_RATE_SPAN = 1e18;
    uint256 internal constant USDC_TO_WAD = 1e12;

    MetaVifi internal meta;
    ViFiFactory internal factory;
    SsammSwapper internal swapper;
    CoreCaller internal holder;
    ssAMMHook internal hook;
    bytes32 internal id;

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        swapper = new SsammSwapper(meta);
        holder = new CoreCaller(Addresses.POOL_MANAGER, address(meta));

        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), GENESIS_FLOAT);
        meta.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
    }

    /// @dev Admits NGN at the oracle rate `rate`, with the vpAMM opening at `premium`
    function _open(uint256 rate, uint256 premium) internal {
        _fixtureGate();
        bytes32 currency = keccak256(bytes("NGN"));
        oracleGate.registerCurrency(currency, rate, DataTypes.OracleGuardParams(1_000, 2_500, 1 days, 1 days, 3 days));
        oracleGate.bindProofRequest(
            currency,
            DataTypes.RateProofRequestParams(
                address(this),
                DataTypes.SourceDateFormat.MonthNameDayYear,
                7 days,
                "https://test.example/",
                keccak256("fixture")
            )
        );
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: address(oracleGate),
                issuer: issuer,
                provision: PROVISION,
                premium: premium,
                buffer: 0.5e18,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    function _ftIs0() internal view returns (bool) {
        DataTypes.Currency memory c = meta.currency(id);
        return V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
    }

    /// @dev The pool's reserves as (vFiat, rwaFiat), each in its own token's units
    function _legs() internal view returns (uint256 ft, uint256 rwa) {
        (uint256 r0, uint256 r1) = hook.reserves();
        (ft, rwa) = _ftIs0() ? (r0, r1) : (r1, r0);
    }

    /// @dev Sells `bps` of the reserve on the sold-into leg into the pool: rwaFiat bought on the market, or vFiat that
    /// an expansion paid out
    function _skew(bool rwaIn, uint256 bps) internal {
        (uint256 ft, uint256 rwa) = _legs();
        if (rwaIn) {
            uint256 amount = Math.mulDiv(rwa, bps, BPS);
            if (amount == 0) return;
            fundCNGN(address(swapper), amount);
            swapper.swap(id, true, amount);
            return;
        }
        fundUSDC(address(holder), EXPAND_USDC);
        holder.expand(id, -int256(EXPAND_USDC), address(swapper));
        IERC20 vFiat = IERC20(address(meta.currency(id).ft));
        uint256 sold = Math.min(vFiat.balanceOf(address(swapper)), Math.mulDiv(ft, bps, BPS));
        if (sold == 0) return;
        swapper.swap(id, false, sold);
    }

    /// @dev The close: the Guardian co-signs, the Curator declares, the Issuer takes its book in kind, and the keeper
    /// sweeps what no owner holds. Returns the vFiat the sweep parked and the USDC it is worth at the locked rate
    function _closeAndSweep() internal returns (uint256 parked, uint256 lockedD, uint256 worth) {
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "the currency closed");
        vm.prank(issuer);
        keeper.claimBook(id);
        assertEq(hook.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "only the ownerless row is left");

        (parked,) = keeper.sweepssAMM(id);
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.zF, parked, "the sweep parked the row's vFiat in zF");
        lockedD = c.lockedD;
        worth = Math.mulDiv(parked, 1e18, lockedD) / USDC_TO_WAD;
    }

    /// @dev One close at `rate`, after a skew of `bps` in the direction asked, and what the row is worth
    function _scenario(uint256 rate, bool rwaIn, uint256 bps) internal returns (uint256 parked, uint256 lockedD) {
        _open(rate, Math.max(rate / PREMIUM_DIVISOR, 1));
        if (bps != 0) _skew(rwaIn, bps);
        uint256 worth;
        (parked, lockedD, worth) = _closeAndSweep();
        console.log("rate (WAD)        ", rate);
        console.log("locked rate (WAD) ", lockedD);
        console.log("row vFiat (wei)   ", parked);
        assertGt(lockedD, RATE_FLOOR, "the locked rate is above one");
        assertEq(worth, 0, "the row is worth 0 raw USDC at the locked rate");
    }

    /// @dev The pinned close: the fixture's NGN rate, a balanced pool. The row holds vFiat, and it is worth nothing
    function test_sweep_theOwnerlessRowIsWorthNothingAfterAClose() public {
        _open(NGN_GENESIS_RATE, PREMIUM);
        (uint256 parked, uint256 lockedD, uint256 worth) = _closeAndSweep();

        console.log("locked rate (WAD) ", lockedD);
        console.log("row vFiat (wei)   ", parked);
        assertGt(parked, 0, "not vacuous: the row holds vFiat");
        assertEq(worth, 0, "and it is worth 0 raw USDC at the locked rate");
        // One raw unit needs a locked rate no higher than parked * 1e18 / 1e12
        assertGt(
            lockedD, Math.mulDiv(parked, 1e18, USDC_TO_WAD), "the locked rate is far above what one raw unit needs"
        );
    }

    /// @dev The rate is anywhere the oracle admits and the pool is skewed either way by up to five times its reserve on the leg sold into
    /// @dev Unoptimized, 1,000 runs took 30.7 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    function test_fuzz_sweep_theOwnerlessRowIsWorthNothingAtEveryAdmittedRate(
        uint256 rateSeed,
        bool lowRates,
        bool rwaIn,
        uint256 skewSeed
    ) public {
        uint256 rate = lowRates
            ? bound(rateSeed, RATE_FLOOR + 1, RATE_FLOOR + LOW_RATE_SPAN)
            : bound(rateSeed, RATE_FLOOR + 1, RATE_CEILING - 1);
        _scenario(rate, rwaIn, bound(skewSeed, 0, MAX_SKEW_BPS));
    }

    /// @dev The two ends of the admitted range, each with a deep skew either way
    function test_sweep_theOwnerlessRowIsWorthNothingAtTheEndsOfTheRange() public {
        uint256 snapshot = vm.snapshotState();
        _scenario(RATE_FLOOR + 1, true, MAX_SKEW_BPS);
        vm.revertToState(snapshot);
        snapshot = vm.snapshotState();
        _scenario(RATE_FLOOR + 1, false, MAX_SKEW_BPS);
        vm.revertToState(snapshot);
        snapshot = vm.snapshotState();
        _scenario(RATE_CEILING - 1, true, MAX_SKEW_BPS);
        vm.revertToState(snapshot);
        _scenario(RATE_CEILING - 1, false, MAX_SKEW_BPS);
    }
}
