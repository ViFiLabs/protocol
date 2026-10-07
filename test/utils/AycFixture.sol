// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Errors} from "src/utils/Errors.sol";
import {IAYCRegistry} from "src/interfaces/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";
import {BackingBound} from "test/BackingBound.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";

/// @notice The core's AYC seam: binding the venue, deploying idle dollars into it, paying
/// exact dollars back out of it, and canon's singleton backing bound over every path that
/// moves money.
/// @dev The fixture is `Mint.t.sol`'s -- float, factory, hook, router, one or two
/// registered currencies -- plus the venue, because the invariant under test is a statement
/// about `A_U` AND every `S_U(i)` at once and cannot be posed against a core with no
/// registry. `meta` is a `MetaVifiHarness` so the mint helper below can drive `_mint`
/// directly, the same reason `Mint.t.sol` needs one -- `split`, the function this fixture
/// used to call, is gone now that `expansion` supersedes it.
abstract contract AycFixture is ForkFixture {
    /// @dev The venue's plausibility ceiling: a gain may not exceed 20% over the cost
    /// basis. Far above anything sUSDS earns on these horizons -- 30 days is ~0.5% --
    /// so it never binds on honest yield, while a venue claiming a multiple of what
    /// went in is clamped to the basis plus this.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    // How far above par sUSDS may be priced before a deploy refuses; see
    // `SusdsAdapter.maxPremiumBps`. 2,000 bps admits the live rate at `FORK_BLOCK`.
    uint256 internal constant MAX_PREMIUM_BPS = 2_000;

    MetaVifiHarness internal meta;
    SusdsAdapter internal adapter;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    address internal rateSource;

    address internal router = makeAddr("router");

    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    // HALVED WHEN THE AIRLOCK SPLIT LANDED, and halved rather than the float being raised.
    // Genesis commits the WHOLE provision to the currency now -- `(1-zeta)` to its escrow
    // and `zeta` to its hub -- where it used to commit only the `(1-zeta)` mint leg and
    // leave the buffer in `A_U`. Every friction figure in this suite is a MEASURED PSM3
    // rounding on a specific pair of amounts, so the fixture that had to be preserved is
    // `A_U = 50,000` with `100,000` idle, not the provision: 50,000 at zeta = 0.5 commits
    // exactly what 100,000 used to, leaving the venue's arithmetic untouched. Raising the
    // float instead moves every deposit and every withdrawal onto different amounts, and
    // the measured 1-unit frictions below silently become zero.
    uint256 internal constant PROVISION = 50_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    uint256 internal constant MINT_IN = 10_000e6;

    // A second currency, so the sum in the invariant is a sum. Its provision and its mint
    // are deliberately unequal to the first's: with two equal terms, a Sigma is
    // indistinguishable from twice the first element.
    uint256 internal constant PROVISION_2 = 30_000e6;
    uint256 internal constant MINT_IN_2 = 4_000e6;

    // I_R is 5% of the fixture gate genesis rate.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public virtual override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployCore();
        // `lp` stands in for the vault, as `Genesis.t.sol` binds it.
        meta.setVault(lp);
        adapter = new SusdsAdapter(address(meta), MAX_PREMIUM_BPS);
        meta.listAdapter(address(adapter), DataTypes.AdmissionParams(type(uint256).max, MAX_GAIN_BPS));
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    /// @dev A fresh core with no venue and no strategy -- what the pointer guards below
    /// need, since setUp's bind is once-only. Mirrors `Float.t.sol`'s `_deployCore`.
    function _deployCore() internal returns (MetaVifiHarness) {
        return _deployGovernedHarness(RR_MAX);
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        return _createCurrency("NGN", PROVISION);
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so the
    /// second currency here cannot reuse the first's. `hook` keeps the most recent, which is
    /// all this suite ever reads it for.
    function _createCurrency(string memory currencyName, uint256 provision) internal returns (bytes32) {
        return _createCurrency(currencyName, provision, GAMMA);
    }

    /// @dev Fee-bearing variant. The two-term/four-term `E_U` split below is invisible at
    /// `GAMMA = 0`, so a test that can tell them apart needs a currency that actually accrues
    /// `Q_U`/`B_U`.
    function _createCurrency(string memory currencyName, uint256 provision, uint256 gamma_) internal returns (bytes32) {
        hook = _deployHookFor(SSAMM_A);
        return keeper.createCurrency(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(currencyName, rateSource),
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: gamma_,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _mint(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(router, usdcIn);
        vm.startPrank(router);
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
        vm.stopPrank();
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    function _ids(bytes32 a) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](1);
        ids[0] = a;
    }

    function _ids(bytes32 a, bytes32 b) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](2);
        ids[0] = a;
        ids[1] = b;
    }

    /// @dev Canon's singleton row, `core-maths.md:154`:
    /// `M_U = A_U + Sum E_U(i) <= value(USDC) + value(AYC)`, with `E_U` the FULL four-term
    /// escrow `S_U + Q_U + B_U + H_U` (`:147`). Asserted on every path below that moves money,
    /// the way `Mint.t.sol`'s `_assertParkedBooksAreCovered` is.
    /// @dev THE `qU`/`bU` TERMS ARE THE FEE'S, AND THE BOUND WAS UNDERSTATED WITHOUT THEM. This read
    /// `aU + Sum (sU + hU)` while the protocol charged nothing — the same number only because
    /// `Q_U = B_U = 0`. Canon's P1 row books `+alpha*Delta^in_U*gamma` and
    /// `+beta*Delta^in_U*gamma` into those two buckets (`:597`) against an `E_U` rising by the
    /// GROSS `Delta^in_U`, so at any nonzero `gamma` a sum that stopped at `sU + hU` would fall
    /// short of the custodied dollars by exactly the fee and pass this bound for the one reason
    /// it must never pass for: a bucket dropped from the left-hand side. The suites in this file
    /// all register at `GAMMA = 0`, so the two terms are zero here and the assertions below are
    /// unchanged in value — `Fees.t.sol` is where they are made to carry weight.
    /// @dev IT SUMS `bU` EVEN THOUGH `navL()` DOES NOT, AND THE TWO ARE ASKING DIFFERENT
    /// QUESTIONS. This is a SOLVENCY bound over `M_U` — every dollar the singleton is
    /// accountable for, whoever it is owed to — and Proposition 9 assigns `B_U` to the Beta
    /// claimant `pi_U` (`:671`), which is still inside `M_U`. `navL()` is the vault's book
    /// alone, so it takes `Q_U` and leaves `B_U` out. Dropping `B_U` here would let rent owed
    /// to the Guarantor go unbacked and unnoticed.
    /// @dev THE `H_U` TERM IS WHAT KEEPS THIS HONEST ACROSS THE AIRLOCK SPLIT. Genesis draws
    /// the buffer out of `A_U` into the currency's hub, so a Sigma that summed `sU` alone
    /// would under-report `M_U` by `zeta*Delta^gen_U` per currency and pass this bound for
    /// the one reason it must never pass for: a bucket dropped on the left-hand side.
    /// @dev AN INEQUALITY, WHERE AN IDLE-ASSET BUILD COULD ASSERT AN EQUALITY, and the generalisation is the
    /// point. `aU + Sum sU == usdc.balanceOf(core)` was true only while the assets sat idle;
    /// once they earn, the asset side may exceed the buckets and the equality has to go. The
    /// direction that survives is the one that matters: buckets ABOVE backing is the protocol
    /// owing more than it holds, and backing above buckets is unrecognised yield, which is
    /// safe and is what `markYield` turns into headroom.
    /// @dev The Sigma is taken over ids the caller names rather than off `currencyIds`,
    /// which exposes no length -- and passing them explicitly is what lets the two-currency
    /// journey below assert a real sum rather than a read of the first element.
    function _assertBackingCoversBuckets(bytes32[] memory ids, string memory when) internal view {
        assertLe(_mU(ids), _valueAum(), string.concat("M_U <= value(USDC) + value(AYC) ", when));
    }

    /// @dev Both sides of the bound come from `BackingBound`, not from this file. `Impairment.t.sol`
    /// measures the SLACK in the same bound, `value(AUM) - M_U`, on a different venue; one
    /// definition is what stops the quantity a mark may absorb and the quantity this suite checks
    /// the protocol against from drifting apart.
    function _mU(bytes32[] memory ids) internal view returns (uint256) {
        return BackingBound.mU(meta, ids);
    }

    function _valueAum() internal view returns (uint256) {
        return BackingBound.valueAum(meta);
    }
}
