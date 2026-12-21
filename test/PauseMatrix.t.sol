// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {SsammOnlySwapper} from "test/StaleExit.t.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";

/// @notice Every door of the protocol classed by what the Guardian pause does to it, driven by a Guardian that
/// pauses, releases and lets time run, and by callers that try each door.
/// @dev Three classes. A user door of a currency is refused while the protocol or that currency is paused, and
/// open otherwise. A vault entry is refused while the protocol is paused and ignores a currency pause. A role door,
/// a core-internal door and the wind-down set never raise a pause error. A refusal is matched as exact bytes, as the
/// door surfaces it: raw from the keeper and the core, wrapped by the v4 pool manager when it comes out of a hook.
/// The campaign records a violation instead of reverting, so the handlers themselves never revert.
contract PauseMatrixHandler is Test {
    /// @dev Table A (the ssAMM user doors), table C (the core user doors) and `claimFiat`, then every mutating vault
    /// entry of table B (the Curator's timing setter last), then the role doors of table D and the always-open doors
    /// of table E, then the Curator's three doors for a silent venue, which no pause stops.
    enum Door {
        Swap,
        AddLiquidity,
        RequestRemoveLiquidity,
        RemoveLiquidity,
        ClaimBook,
        SweepssAMM,
        Expansion,
        Contraction,
        ClaimRent,
        EnforceTermination,
        ClaimFiat,
        VaultDeposit,
        VaultMint,
        VaultRequestRedeem,
        VaultRollOpenEpoch,
        VaultFulfillEpoch,
        VaultFund,
        VaultRedeem,
        VaultWithdraw,
        VaultClearDust,
        VaultSetFees,
        VaultSetOperator,
        VaultSetEpochTiming,
        AddDepth,
        RemoveDepth,
        PushToHub,
        PullFromHub,
        DeployHubToHeadroom,
        DeployIdle,
        CollectManagerFee,
        PutFloat,
        DrawFloat,
        RegisterCurrency,
        MarkYield,
        RealizeForLoss,
        ConvertExcessHeadroom,
        DeclareTermination,
        CosignTermination,
        SyncTheta,
        WriteDown,
        ForceDelistAdapter,
        RecoverRetiredVenue,
        TerminateAt
    }

    enum Class {
        Currency,
        GlobalOnly,
        Open
    }

    /// @dev TerminateAt is the one door the pause opens instead of closing: it reverts unless the protocol or the
    /// currency is paused. It sits past the doors the random draw and the walks cover, and runs through
    /// `attemptTerminateAt` with its own expectation and counters.
    uint256 internal constant COSIGN_LAPSE = 7 days;

    /// @dev One door call: who makes it, what it calls, and whether to leave it unmade because a precondition the
    /// door checks before its pause gate is missing.
    struct Call {
        address caller;
        address target;
        bytes data;
        bool skip;
    }

    uint256 internal constant DOOR_COUNT = uint256(Door.TerminateAt);
    /// @dev A venue the core never listed: the silent-venue doors refuse it by their own check, which is how the
    /// matrix sees that no pause gate stands in front of them
    address internal constant UNLISTED_VENUE = address(0xBEEF);
    bytes32 internal constant EVIDENCE = keccak256("matrix");
    uint256 internal constant SWAP_FIAT_IN = 100_000e6;
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant VAULT_USDC_IN = 5_000e6;
    uint256 internal constant VAULT_MINT_SHARES = 1e18;
    /// @dev The rwaFiat pool leg is 6 decimals and the vFiat 18, and the pool prices them at parity
    uint256 internal constant FIAT_SCALE = 1e12;
    uint256 internal constant SMALL = 1e6;
    uint256 internal constant ONE_USDC_IN_WAD = 1e12;
    uint256 internal constant MAX_WARP_STEP = 6 hours;
    uint256 internal constant MAX_WARP_TOTAL = 20 days;
    /// @dev One of every this many `closeB` draws closes the second currency
    uint256 internal constant CLOSE_ONE_IN = 6;

    bytes4 internal constant SSAMM_PROTOCOL_PAUSED = bytes4(keccak256("ssAMM__ProtocolPaused(uint256)"));
    bytes4 internal constant SSAMM_CURRENCY_PAUSED = bytes4(keccak256("ssAMM__CurrencyPaused(bytes32,uint256)"));

    MetaVifi internal meta;
    VifiKeeper internal keeper;
    VifiUSDC internal vault;
    TestSwapper internal router;
    SsammOnlySwapper internal swapper;
    address internal factory;
    address internal issuer;
    bytes32[2] internal ids;

    address internal trader = makeAddr("matrixTrader");
    address internal alice = makeAddr("matrixAlice");
    address internal bob = makeAddr("matrixBob");

    /// @dev What a run did, for the deterministic tests and the log. No campaign asserts a count.
    uint256[42] public ran;
    uint256[42] public refused;
    uint256 public terminateAtRan;
    uint256 public terminateAtRefused;
    uint256 public warped;
    uint256 public violations;
    Door public firstViolationDoor;
    string public firstViolation;

    constructor(
        MetaVifi _meta,
        VifiKeeper _keeper,
        VifiUSDC _vault,
        TestSwapper _router,
        SsammOnlySwapper _swapper,
        address _factory,
        address _issuer,
        bytes32 idA,
        bytes32 idB
    ) {
        meta = _meta;
        keeper = _keeper;
        vault = _vault;
        router = _router;
        swapper = _swapper;
        factory = _factory;
        issuer = _issuer;
        ids = [idA, idB];
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Campaign handlers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Guardian pauses the protocol or one currency, or releases it, for a duration drawn from a few
    /// choices that include the configured maximum
    function pause(uint256 scopeSeed, uint256 durationSeed) external {
        uint256[4] memory options = [uint256(0), 1 hours, 1 days, meta.pauseMax()];
        uint256 duration = options[durationSeed % options.length];
        uint256 scope = scopeSeed % 3;
        if (scope == 0) meta.pause(true, bytes32(0), duration);
        else meta.pause(false, ids[scope - 1], duration);
    }

    /// @dev Time moves by a few hours, or lands one second before the nearest deadline, or on it
    function warp(uint256 seed) external {
        if (warped >= MAX_WARP_TOTAL) return;
        uint256 target = block.timestamp + 1 + (seed >> 8) % MAX_WARP_STEP;
        uint256 next = _nextDeadline();
        uint256 mode = seed % 4;
        if (next != 0 && mode < 2) target = mode == 0 ? next - 1 : next;
        if (target <= block.timestamp) return;
        warped += target - block.timestamp;
        vm.warp(target);
    }

    /// @dev A caller tries one door on one currency
    function door(uint256 doorSeed, uint256 currencySeed) external {
        attempt(Door(doorSeed % DOOR_COUNT), currencySeed % 2);
    }

    /// @dev A Curator tries the paused close on one currency, at the protocol rate
    function terminateAtDoor(uint256 currencySeed) external {
        attemptTerminateAt(currencySeed % 2);
    }

    /// @dev Now and then the second currency closes, so its termination doors and claims are live
    function closeB(uint256 seed) external {
        if (seed % CLOSE_ONE_IN != 0) return;
        terminateB();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Scripted entry points                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Gives the trader vFiat in both currencies, so a contraction and a claim have something to move
    function prelude() external {
        attempt(Door.Expansion, 0);
        attempt(Door.Expansion, 1);
    }

    /// @dev The Guardian co-signs and the Curator declares, on the second currency
    function terminateB() public {
        attempt(Door.CosignTermination, 1);
        attempt(Door.DeclareTermination, 1);
    }

    /// @dev Tries `d` on currency `index` and judges the outcome against the door's class
    function attempt(Door d, uint256 index) public {
        bytes32 id = ids[index];
        (bool judged, bool mustRefuse, bytes memory expected) = _expectation(d, id);
        Call memory c = _build(d, id);
        if (c.skip) return;

        vm.prank(c.caller);
        (bool ok, bytes memory reason) = c.target.call(c.data);

        if (!judged) {
            if (ok) ran[uint256(d)]++;
            return;
        }
        if (mustRefuse) {
            if (ok) {
                _violate(d, "ran while paused");
            } else if (keccak256(reason) != keccak256(expected)) {
                _violate(d, "refused with another error");
            } else {
                refused[uint256(d)]++;
            }
        } else if (!ok && _isPauseRevert(reason)) {
            _violate(d, "refused by a pause that does not cover it");
        } else if (ok) {
            ran[uint256(d)]++;
        }
    }

    /// @dev Tries the paused close on currency `index` at the protocol rate, which is in the band. Judged where the
    /// checks ahead of the pause check pass (live, co-signed and the co-sign unlapsed): it must be refused with
    /// `Core__NotPaused` exactly while nothing is paused, and a pause refusal must never come out of it
    function attemptTerminateAt(uint256 index) public {
        bytes32 id = ids[index];
        DataTypes.Currency memory c = meta.currency(id);
        uint256 supply = c.rt.totalSupply();
        if (supply == 0) return;
        uint256 cosignedAt = meta.cosignedAtOf(id);
        bool judged = !c.terminated && cosignedAt != 0 && block.timestamp - cosignedAt < COSIGN_LAPSE;
        bool paused = block.timestamp < meta.pausedUntil() || block.timestamp < meta.pausedUntilOf(id);

        (bool ok, bytes memory reason) = address(keeper)
            .call(abi.encodeCall(VifiKeeper.terminateAt, (id, Math.mulDiv(c.ft.totalSupply(), 1e18, supply))));
        if (!judged) return;
        if (!paused) {
            if (ok) {
                _violate(Door.TerminateAt, "ran while nothing is paused");
            } else if (keccak256(reason) != keccak256(abi.encodeWithSelector(Errors.Core__NotPaused.selector, id))) {
                _violate(Door.TerminateAt, "refused with another error");
            } else {
                terminateAtRefused++;
            }
        } else if (!ok && _isPauseRevert(reason)) {
            _violate(Door.TerminateAt, "refused by a pause that opens it");
        } else if (ok) {
            terminateAtRan++;
        }
    }

    function classOf(Door d) public pure returns (Class) {
        if (d <= Door.ClaimFiat) return Class.Currency;
        if (d <= Door.VaultSetEpochTiming) return Class.GlobalOnly;
        return Class.Open;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Expectations                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What the rule says `d` does on `id` right now: whether the call is judged at all, whether it must be
    /// refused, and the exact bytes of the refusal. A door that reads termination before the pause is not judged
    /// for a refusal while the currency is in the wrong state for it.
    function _expectation(Door d, bytes32 id)
        internal
        view
        returns (bool judged, bool mustRefuse, bytes memory expected)
    {
        Class k = classOf(d);
        if (k == Class.Open) return (true, false, "");

        uint256 globalUntil = meta.pausedUntil();
        bool pausedGlobal = block.timestamp < globalUntil;
        if (k == Class.GlobalOnly) {
            return (true, pausedGlobal, abi.encodeWithSelector(Errors.Vault__ProtocolPaused.selector));
        }

        uint256 currencyUntil = meta.pausedUntilOf(id);
        bool pausedCurrency = block.timestamp < currencyUntil;
        if (!pausedGlobal && !pausedCurrency) return (true, false, "");

        bool terminated = meta.currency(id).terminated;
        if ((d == Door.Expansion || d == Door.Contraction || d == Door.EnforceTermination) && terminated) {
            return (false, false, "");
        }
        if (d == Door.ClaimFiat && !terminated) return (false, false, "");

        bool fromSsamm = d == Door.Swap || (d >= Door.AddLiquidity && d <= Door.SweepssAMM);
        bytes memory inner = fromSsamm
            ? (pausedGlobal
                    ? abi.encodeWithSelector(SSAMM_PROTOCOL_PAUSED, globalUntil)
                    : abi.encodeWithSelector(SSAMM_CURRENCY_PAUSED, id, currencyUntil))
            : (pausedGlobal
                    ? abi.encodeWithSelector(Errors.Core__ProtocolPaused.selector, globalUntil)
                    : abi.encodeWithSelector(Errors.Core__CurrencyPaused.selector, id, currencyUntil));

        if (d == Door.Swap) {
            expected = _wrapped(address(meta.currency(id).ssammKey.hooks), inner);
        } else if (d == Door.Expansion || d == Door.Contraction) {
            expected = _wrapped(address(meta.currency(id).varqKey.hooks), inner);
        } else {
            expected = inner;
        }
        return (true, true, expected);
    }

    /// @dev A hook refusal as a swap surfaces it: v4 re-throws the hook's revert inside `WrappedError`
    function _wrapped(address hook, bytes memory inner) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            hook,
            IHooks.beforeSwap.selector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    function _unwrap(bytes memory reason) internal pure returns (bytes memory inner) {
        if (reason.length < 4 || bytes4(reason) != CustomRevert.WrappedError.selector) return reason;
        bytes memory args = new bytes(reason.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = reason[i + 4];
        }
        (,, inner,) = abi.decode(args, (address, bytes4, bytes, bytes));
    }

    /// @dev Whether `reason` is one of the five pause refusals, bare or wrapped by a hook
    function _isPauseRevert(bytes memory reason) internal pure returns (bool) {
        bytes memory inner = _unwrap(reason);
        if (inner.length < 4) return false;
        bytes4 selector = bytes4(inner);
        return selector == Errors.Core__ProtocolPaused.selector || selector == Errors.Core__CurrencyPaused.selector
            || selector == SSAMM_PROTOCOL_PAUSED || selector == SSAMM_CURRENCY_PAUSED
            || selector == Errors.Vault__ProtocolPaused.selector;
    }

    function _violate(Door d, string memory why) internal {
        if (violations == 0) {
            firstViolationDoor = d;
            firstViolation = why;
        }
        violations++;
    }

    /// @dev The nearest pause deadline still ahead, or zero when none is
    function _nextDeadline() internal view returns (uint256 next) {
        uint256[3] memory deadlines = [meta.pausedUntil(), meta.pausedUntilOf(ids[0]), meta.pausedUntilOf(ids[1])];
        for (uint256 i = 0; i < deadlines.length; i++) {
            if (deadlines[i] > block.timestamp && (next == 0 || deadlines[i] < next)) next = deadlines[i];
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Door calls                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Sets up what the door needs, then names the call. The funding and the approvals happen here, so the call
    /// itself is the one call made under the caller's prank.
    function _build(Door d, bytes32 id) internal returns (Call memory c) {
        IERC20 ft = IERC20(address(meta.currency(id).ft));
        IERC20 cngn = IERC20(Addresses.CNGN);
        address self = address(this);

        if (d == Door.Swap) {
            deal(address(cngn), trader, SWAP_FIAT_IN);
            vm.prank(trader);
            cngn.approve(address(swapper), SWAP_FIAT_IN);
            c = Call(
                trader,
                address(swapper),
                abi.encodeCall(SsammOnlySwapper.fiatToVfiat, (id, SWAP_FIAT_IN, trader)),
                false
            );
        } else if (d == Door.AddLiquidity) {
            uint256 vfiat = ft.balanceOf(trader) / 2;
            uint256 fiat = vfiat / FIAT_SCALE;
            deal(address(cngn), trader, fiat);
            vm.startPrank(trader);
            ft.approve(address(keeper), vfiat);
            cngn.approve(address(keeper), fiat);
            vm.stopPrank();
            c = Call(trader, address(keeper), abi.encodeCall(VifiKeeper.addLiquidity, (id, vfiat, fiat, 0)), false);
        } else if (d == Door.RequestRemoveLiquidity) {
            uint256 shares = ssAMMHook(address(meta.currency(id).ssammKey.hooks)).shares(issuer) / 10;
            c = Call(issuer, address(keeper), abi.encodeCall(VifiKeeper.requestRemoveLiquidity, (id, shares)), false);
        } else if (d == Door.RemoveLiquidity) {
            c = Call(issuer, address(keeper), abi.encodeCall(VifiKeeper.removeLiquidity, (id, 0, 0)), false);
        } else if (d == Door.ClaimBook) {
            c = Call(issuer, address(keeper), abi.encodeCall(VifiKeeper.claimBook, (id)), false);
        } else if (d == Door.SweepssAMM) {
            c = Call(trader, address(keeper), abi.encodeCall(VifiKeeper.sweepssAMM, (id)), false);
        } else if (d == Door.Expansion) {
            deal(Addresses.USDC, address(router), EXPAND_IN, true);
            c = Call(trader, address(router), abi.encodeCall(TestSwapper.expansion, (id, EXPAND_IN, trader)), false);
        } else if (d == Door.Contraction) {
            uint256 held = ft.balanceOf(trader) / 2;
            if (held == 0) {
                c.skip = true;
                return c;
            }
            vm.prank(trader);
            ft.transfer(address(router), held);
            c = Call(trader, address(router), abi.encodeCall(TestSwapper.contraction, (id, held, trader)), false);
        } else if (d == Door.ClaimRent) {
            c = Call(trader, address(meta), abi.encodeCall(MetaVifi.claimRent, (id, issuer)), false);
        } else if (d == Door.EnforceTermination) {
            c = Call(trader, address(keeper), abi.encodeCall(VifiKeeper.enforceTermination, (id)), false);
        } else if (d == Door.ClaimFiat) {
            uint256 held = ft.balanceOf(trader) / 2;
            if (held == 0) {
                c.skip = true;
                return c;
            }
            c = Call(trader, address(meta), abi.encodeCall(MetaVifi.claimFiat, (id, held)), false);
        } else if (d <= Door.VaultSetEpochTiming) {
            c = _buildVault(d);
        } else if (d == Door.AddDepth) {
            c = Call(
                self, address(keeper), abi.encodeCall(VifiKeeper.addDepth, (id, SMALL, 1, type(uint160).max)), false
            );
        } else if (d == Door.RemoveDepth) {
            c = Call(self, address(keeper), abi.encodeCall(VifiKeeper.removeDepth, (id, ONE_USDC_IN_WAD)), false);
        } else if (d == Door.PushToHub) {
            c = Call(self, address(meta), abi.encodeCall(MetaVifi.pushToHub, (id, SMALL)), false);
        } else if (d == Door.PullFromHub) {
            c = Call(self, address(meta), abi.encodeCall(MetaVifi.pullFromHub, (id, SMALL)), false);
        } else if (d == Door.DeployHubToHeadroom) {
            c = Call(self, address(meta), abi.encodeCall(MetaVifi.deployHubToHeadroom, (id, SMALL)), false);
        } else if (d == Door.DeployIdle) {
            c = Call(
                self, address(meta), abi.encodeWithSignature("deployIdle(address,uint256)", address(0xBEEF), 0), false
            );
        } else if (d == Door.CollectManagerFee) {
            c = Call(self, address(meta), abi.encodeCall(MetaVifi.collectManagerFee, (trader, 0)), false);
        } else if (d == Door.PutFloat) {
            c = Call(address(vault), address(meta), abi.encodeCall(MetaVifi.putFloat, (0)), false);
        } else if (d == Door.DrawFloat) {
            c = Call(address(vault), address(meta), abi.encodeCall(MetaVifi.drawFloat, (0)), false);
        } else if (d == Door.RegisterCurrency) {
            DataTypes.Currency memory none;
            GenesisMath.Genesis memory noGenesis;
            c = Call(factory, address(meta), abi.encodeCall(MetaVifi.registerCurrency, (id, none, noGenesis, 0)), false);
        } else if (d == Door.MarkYield) {
            c = Call(self, address(keeper), abi.encodeCall(VifiKeeper.markYield, ()), false);
        } else if (d == Door.RealizeForLoss) {
            c = Call(self, address(keeper), abi.encodeCall(VifiKeeper.realizeForLoss, ()), false);
        } else if (d == Door.ConvertExcessHeadroom) {
            c = Call(self, address(meta), abi.encodeCall(MetaVifi.convertExcessHeadroom, (id)), false);
        } else if (d == Door.DeclareTermination) {
            c = Call(self, address(keeper), abi.encodeCall(VifiKeeper.declareTermination, (id)), false);
        } else if (d == Door.CosignTermination) {
            c = Call(self, address(meta), abi.encodeCall(MetaVifi.cosignTermination, (id)), false);
        } else if (d == Door.WriteDown) {
            c = Call(self, address(keeper), abi.encodeCall(VifiKeeper.writeDown, (UNLISTED_VENUE, 0, EVIDENCE)), false);
        } else if (d == Door.ForceDelistAdapter) {
            c = Call(self, address(meta), abi.encodeCall(MetaVifi.forceDelistAdapter, (UNLISTED_VENUE)), false);
        } else if (d == Door.RecoverRetiredVenue) {
            c = Call(self, address(meta), abi.encodeCall(MetaVifi.recoverRetiredVenue, (UNLISTED_VENUE)), false);
        } else {
            c = Call(
                address(meta.currency(id).ssammKey.hooks),
                address(meta),
                abi.encodeCall(MetaVifi.syncTheta, (id)),
                false
            );
        }
    }

    function _buildVault(Door d) internal returns (Call memory c) {
        IERC20 usdc = IERC20(Addresses.USDC);
        address v = address(vault);
        if (d == Door.VaultDeposit || d == Door.VaultMint) {
            deal(address(usdc), alice, VAULT_USDC_IN, true);
            vm.prank(alice);
            usdc.approve(v, VAULT_USDC_IN);
            bytes memory data = d == Door.VaultDeposit
                ? abi.encodeCall(VifiUSDC.deposit, (VAULT_USDC_IN, alice))
                : abi.encodeCall(VifiUSDC.mint, (VAULT_MINT_SHARES, alice));
            c = Call(alice, v, data, false);
        } else if (d == Door.VaultRequestRedeem) {
            uint256 shares = vault.balanceOf(alice) / 4;
            c = Call(alice, v, abi.encodeCall(VifiUSDC.requestRedeem, (shares, alice, alice)), false);
        } else if (d == Door.VaultRollOpenEpoch) {
            c = Call(trader, v, abi.encodeCall(VifiUSDC.rollOpenEpoch, ()), false);
        } else if (d == Door.VaultFulfillEpoch) {
            c = Call(trader, v, abi.encodeCall(VifiUSDC.fulfillEpoch, ()), false);
        } else if (d == Door.VaultFund) {
            c = Call(trader, v, abi.encodeCall(VifiUSDC.fund, ()), false);
        } else if (d == Door.VaultRedeem) {
            uint256 shares = vault.maxRedeem(alice) / 2;
            c = Call(alice, v, abi.encodeCall(VifiUSDC.redeem, (shares, alice, alice)), false);
        } else if (d == Door.VaultWithdraw) {
            uint256 assets = vault.maxWithdraw(alice) / 2;
            c = Call(alice, v, abi.encodeCall(VifiUSDC.withdraw, (assets, alice, alice)), false);
        } else if (d == Door.VaultClearDust) {
            c = Call(trader, v, abi.encodeCall(VifiUSDC.clearDust, (alice)), false);
        } else if (d == Door.VaultSetFees) {
            c = Call(address(this), v, abi.encodeCall(VifiUSDC.setFees, (25, 25, 0, 0)), false);
        } else if (d == Door.VaultSetOperator) {
            c = Call(alice, v, abi.encodeCall(VifiUSDC.setOperator, (bob, true)), false);
        } else {
            c = Call(address(this), v, abi.encodeCall(VifiUSDC.setEpochTiming, (1 days, 2 days)), false);
        }
    }
}

/// @notice The core, the real vault, the keeper and two currencies, with the Guardian's handler holding every role
abstract contract PauseMatrixBase is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant GENESIS_HUB = 50_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;
    uint256 internal constant PAUSE_FOR = 1 days;

    MetaVifi internal meta;
    VifiUSDC internal vault;
    PauseMatrixHandler internal handler;
    bytes32 internal idA;
    bytes32 internal idB;

    function setUp() public virtual override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        TestSwapper router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        SsammOnlySwapper swapper = new SsammOnlySwapper(Addresses.POOL_MANAGER, address(meta));
        vault = new VifiUSDC(address(meta), Addresses.USDC, address(governance), 1 days, 2 days);
        meta.setVault(address(vault));
        governance.bindVault(address(vault));
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        fundUSDC(lp, 2 * GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), 2 * GENESIS_FLOAT);
        vault.deposit(2 * GENESIS_FLOAT, lp);
        vm.stopPrank();
        vault.setFees(25, 25, 0, 0);

        idA = _openCurrency("NGN");
        idB = _openCurrency("NGN2");

        handler = new PauseMatrixHandler(meta, keeper, vault, router, swapper, address(factory), issuer, idA, idB);
        VifiGovernance gov = governance;
        gov.grantRole(gov.GUARDIAN_ROLE(), address(handler), 0);
        gov.grantRole(gov.CURATOR_ROLE(), address(handler), 0);
        gov.grantRole(gov.ALLOCATOR_ROLE(), address(handler), 0);
        gov.grantRole(gov.OWNER_ROLE(), address(handler), 0);
    }

    function _openCurrency(string memory currencyName) internal returns (bytes32 id) {
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor(currencyName),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        meta.pushToHub(id, GENESIS_HUB);
    }
}

/// @notice The campaign: a Guardian pausing and releasing, time running, and callers trying every door, in any order
/// @dev A door that breaks its class is recorded as a violation, and the invariant reads the count. No handler call
/// reverts. The deterministic tests below make the same doors run and be refused with fixed scripts, so the campaign
/// never needs a count of its own.
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract PauseMatrixTest is PauseMatrixBase {
    function setUp() public override {
        super.setUp();
        handler.prelude();

        targetContract(address(handler));
        targetSender(makeAddr("pauseMatrixSender"));
        bytes4[] memory selectors = new bytes4[](5);
        selectors[0] = PauseMatrixHandler.pause.selector;
        selectors[1] = PauseMatrixHandler.warp.selector;
        selectors[2] = PauseMatrixHandler.door.selector;
        selectors[3] = PauseMatrixHandler.closeB.selector;
        selectors[4] = PauseMatrixHandler.terminateAtDoor.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @dev Every door keeps its class under any order of pauses, releases, time and calls: a user door of a currency
    /// is refused exactly while the protocol or its currency is paused, with the exact bytes, a vault entry exactly
    /// while the protocol is paused, and no other door ever raises a pause error
    function invariant_everyDoorKeepsItsClass() public view {
        assertEq(handler.violations(), 0, handler.firstViolation());
    }

    uint256 internal constant DOORS = 42;
    uint256 internal constant FUZZ_STEPS = 24;
    /// @dev Past the vault's epoch length and cooldown (2 days and 1 day), so a queued request is eligible
    uint256 internal constant QUEUE_WAIT = 3 days + 1;
    uint256 internal constant MAX_STRIKES = 4;
    uint256 internal constant SMALL = 1e6;
    uint256 internal constant ONE_USDC_IN_WAD = 1e12;

    PauseMatrixHandler.Door internal constant SWAP = PauseMatrixHandler.Door.Swap;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Deterministic scripts                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The handler's door table has as many doors as this suite walks, and TerminateAt, which the pause opens
    /// instead of closing, is the one door past them
    function test_doorTable_hasAsManyDoorsAsTheSuiteWalks() public pure {
        assertEq(uint256(type(PauseMatrixHandler.Door).max), DOORS);
        assertEq(uint256(PauseMatrixHandler.Door.TerminateAt), DOORS);
    }

    /// @dev terminateAt is the inverse door. Co-signed with nothing paused it is refused with `Core__NotPaused`, at
    /// the deadline second too; inside a currency pause it runs and closes the currency. A sibling's pause does not
    /// open it. A protocol-wide pause opens it for every co-signed currency
    function test_terminateAt_isRefusedUnpausedAndRunsInsideAPause() public {
        handler.attempt(PauseMatrixHandler.Door.CosignTermination, 0);
        handler.attempt(PauseMatrixHandler.Door.CosignTermination, 1);

        handler.attemptTerminateAt(0);
        assertEq(handler.terminateAtRefused(), 1, "refused with nothing paused");

        handler.pause(2, 2);
        assertTrue(_isPaused(meta, idB) && !_isPaused(meta, idA), "not vacuous: only the second currency is stopped");
        handler.attemptTerminateAt(0);
        assertEq(handler.terminateAtRefused(), 2, "a sibling's pause does not open it");
        assertFalse(meta.currency(idA).terminated, "and the first currency is live");

        handler.pause(1, 2);
        uint256 until = meta.pausedUntilOf(idA);
        vm.warp(until);
        handler.attemptTerminateAt(0);
        assertEq(handler.terminateAtRefused(), 3, "refused on the deadline second");

        handler.pause(0, 2);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is stopped");
        handler.attemptTerminateAt(0);
        assertEq(handler.terminateAtRan(), 1, "the protocol pause opens it");
        assertTrue(meta.currency(idA).terminated, "and it closed the first currency");

        handler.pause(0, 0);
        handler.pause(2, 2);
        handler.attemptTerminateAt(1);
        assertEq(handler.terminateAtRan(), 2, "a currency pause opens it for that currency");
        assertTrue(meta.currency(idB).terminated, "and it closed the second");
        assertEq(handler.violations(), 0, handler.firstViolation());
    }

    /// @dev Positive control: with no pause on, every door the rule leaves open for a caller runs and none is refused
    function test_noPause_everyDoorRunsAndNoneIsRefused() public {
        uint256[DOORS] memory before = _ranCounts();
        _runAll(0);

        assertEq(handler.violations(), 0, handler.firstViolation());
        for (uint256 d = 0; d < DOORS; d++) {
            assertEq(handler.refused(d), 0, "a door was refused with no pause on");
        }
        PauseMatrixHandler.Door[25] memory expected = _doorsThatRunUnpaused();
        for (uint256 i = 0; i < expected.length; i++) {
            assertGt(handler.ran(uint256(expected[i])), before[uint256(expected[i])], "a door did not run unpaused");
        }
    }

    /// @dev A global pause refuses every user door of every currency, with the exact bytes, and every vault entry. No
    /// role door and no wind-down door is refused, and each of those that ran unpaused still runs. The second currency
    /// is closed first, so the claims of a terminated currency are judged too.
    function test_globalPause_refusesEveryUserDoorAndNoRoleDoor() public {
        handler.terminateB();
        assertTrue(meta.currency(idB).terminated, "not vacuous: the second currency is closed");

        uint256[DOORS] memory before = _ranCounts();
        handler.pause(0, 2);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is stopped");
        _runAll(0);
        _runAll(1);

        assertEq(handler.violations(), 0, handler.firstViolation());
        for (uint256 d = 0; d < DOORS; d++) {
            PauseMatrixHandler.Door door = PauseMatrixHandler.Door(d);
            if (handler.classOf(door) == PauseMatrixHandler.Class.Open) {
                assertEq(handler.refused(d), 0, "a role door or a wind-down door was refused");
            } else {
                assertGt(handler.refused(d), 0, "a user door or a vault entry ran under the global pause");
            }
        }
        PauseMatrixHandler.Door[11] memory roleDoors = _roleDoorsThatRun();
        for (uint256 i = 0; i < roleDoors.length; i++) {
            assertGt(handler.ran(uint256(roleDoors[i])), before[uint256(roleDoors[i])], "a role door did not run");
        }
    }

    /// @dev A currency pause refuses that currency's user doors and nothing else: the sibling's doors, every vault
    /// entry and every role door keep running
    function test_currencyPause_refusesThatCurrencyAndNothingElse() public {
        handler.pause(1, 2);
        assertTrue(_isPaused(meta, idA), "not vacuous: the first currency is stopped");
        assertFalse(_isPaused(meta, idB), "and the second is not");

        uint256[DOORS] memory ranBefore = _ranCounts();
        _runAll(0);
        uint256[DOORS] memory refusedAfterA = _refusedCounts();
        _runAll(1);

        assertEq(handler.violations(), 0, handler.firstViolation());
        for (uint256 d = 0; d < DOORS; d++) {
            PauseMatrixHandler.Door door = PauseMatrixHandler.Door(d);
            PauseMatrixHandler.Class k = handler.classOf(door);
            if (k == PauseMatrixHandler.Class.Currency && door != PauseMatrixHandler.Door.ClaimFiat) {
                assertGt(refusedAfterA[d], 0, "a user door of the paused currency ran");
            }
            assertEq(handler.refused(d), refusedAfterA[d], "the sibling or a non-currency door was refused");
        }
        PauseMatrixHandler.Door[25] memory runs = _doorsThatRunUnpaused();
        for (uint256 i = 0; i < runs.length; i++) {
            PauseMatrixHandler.Door door = runs[i];
            if (handler.classOf(door) == PauseMatrixHandler.Class.Currency) continue;
            assertGt(handler.ran(uint256(door)), ranBefore[uint256(door)], "a door that no pause covers did not run");
        }
        assertGt(handler.ran(uint256(PauseMatrixHandler.Door.VaultDeposit)), 0, "the vault took a deposit");
    }

    /// @dev The deadline is exclusive, for a currency door and for a vault entry: refused one second before it, open
    /// on it, and a zero-duration pause opens at once
    function test_deadline_isExclusiveAndAZeroDurationReleasesAtOnce() public {
        handler.pause(1, 2);
        uint256 until = meta.pausedUntilOf(idA);
        handler.attempt(SWAP, 0);
        assertEq(handler.refused(uint256(SWAP)), 1, "refused inside the pause");
        vm.warp(until - 1);
        handler.attempt(SWAP, 0);
        assertEq(handler.refused(uint256(SWAP)), 2, "refused one second before the deadline");
        uint256 ranBefore = handler.ran(uint256(SWAP));
        vm.warp(until);
        handler.attempt(SWAP, 0);
        assertEq(handler.refused(uint256(SWAP)), 2, "not refused on the deadline");
        assertEq(handler.ran(uint256(SWAP)), ranBefore + 1, "and it ran");

        handler.pause(0, 2);
        PauseMatrixHandler.Door deposit = PauseMatrixHandler.Door.VaultDeposit;
        handler.attempt(deposit, 0);
        assertEq(handler.refused(uint256(deposit)), 1, "the vault refused inside the global pause");
        handler.pause(0, 0);
        assertFalse(_isPausedGlobal(meta), "not vacuous: the pause is released");
        handler.attempt(deposit, 0);
        assertEq(handler.refused(uint256(deposit)), 1, "the vault was open at once");
        assertGt(handler.ran(uint256(deposit)), 0, "and took the deposit");
        assertEq(handler.violations(), 0, handler.firstViolation());
    }

    /// @dev Every gate that reads a deadline is exclusive at it, under the protocol pause and under a currency pause:
    /// the hook's swap, a keeper door and a core door are refused one second before it and run on it
    function test_deadline_everyGateIsExclusiveUnderBothScopes() public {
        PauseMatrixHandler.Door[3] memory gates =
            [PauseMatrixHandler.Door.Swap, PauseMatrixHandler.Door.AddLiquidity, PauseMatrixHandler.Door.ClaimRent];
        for (uint256 g = 0; g < gates.length; g++) {
            _assertExclusiveAtTheDeadline(gates[g], 0);
            _assertExclusiveAtTheDeadline(gates[g], 1);
        }
    }

    /// @dev With the protocol and a currency both paused, every user door of that currency is refused with the
    /// protocol's error, the protocol's deadline being read first. Once the protocol's pause is released the same
    /// doors are refused with the currency's own error.
    function test_bothPauses_theProtocolErrorComesFirstAndTheCurrencyErrorFollowsItsRelease() public {
        handler.pause(1, 2);
        handler.pause(0, 3);
        assertTrue(_isPausedGlobal(meta) && _isPaused(meta, idA), "not vacuous: both pauses stand");

        uint256[DOORS] memory refusedBefore = _refusedCounts();
        _runAll(0);
        uint256[DOORS] memory refusedUnderBoth = _refusedCounts();
        assertEq(handler.violations(), 0, handler.firstViolation());

        handler.pause(0, 0);
        assertFalse(_isPausedGlobal(meta), "not vacuous: the protocol's pause is released");
        assertTrue(_isPaused(meta, idA), "and the currency's stands");
        _runAll(0);
        assertEq(handler.violations(), 0, handler.firstViolation());

        for (uint256 d = 0; d < DOORS; d++) {
            PauseMatrixHandler.Door door = PauseMatrixHandler.Door(d);
            if (handler.classOf(door) != PauseMatrixHandler.Class.Currency) continue;
            if (door == PauseMatrixHandler.Door.ClaimFiat) continue;
            assertGt(refusedUnderBoth[d], refusedBefore[d], "a user door ran under both pauses");
            assertGt(handler.refused(d), refusedUnderBoth[d], "a user door ran under the currency's pause alone");
        }
    }

    /// @dev A closed currency's claim follows the pause of its own currency: a sibling's pause leaves it open, its own
    /// pause refuses it
    function test_claimFiat_followsThePauseOfItsOwnCurrencyOnly() public {
        PauseMatrixHandler.Door claim = PauseMatrixHandler.Door.ClaimFiat;
        handler.terminateB();
        assertTrue(meta.currency(idB).terminated, "not vacuous: the second currency is closed");

        handler.pause(1, 2);
        assertTrue(_isPaused(meta, idA) && !_isPaused(meta, idB), "not vacuous: only the first currency is stopped");
        handler.attempt(claim, 1);
        assertEq(handler.refused(uint256(claim)), 0, "a sibling's pause refused the claim");
        assertEq(handler.ran(uint256(claim)), 1, "and the claim paid");

        handler.pause(2, 2);
        assertTrue(_isPaused(meta, idB), "not vacuous: the closed currency is stopped");
        handler.attempt(claim, 1);
        assertEq(handler.refused(uint256(claim)), 1, "its own currency's pause refused the claim");
        assertEq(handler.violations(), 0, handler.firstViolation());
    }

    /// @dev The Allocator's depth doors run under a global pause until a queued epoch turns eligible. The vault cannot
    /// strike it while the pause stands, so both doors refuse with `Core__DepthDuringEligibleEpoch` for the rest of the
    /// pause, and run again once the pause is released and the epoch is struck.
    function test_globalPause_depthDoorsWaitForAnEligibleEpochUntilItIsStruck() public {
        _queueARedeemOfTheLp();
        meta.pause(true, bytes32(0), meta.pauseMax());
        assertFalse(vault.eligibleUnstruckEpoch(), "not vacuous: nothing is eligible yet");

        vm.warp(block.timestamp + QUEUE_WAIT);
        assertLt(block.timestamp, meta.pausedUntil(), "not vacuous: still inside the pause");
        assertTrue(vault.eligibleUnstruckEpoch(), "the queued epoch is eligible and unpriced");

        vm.expectRevert(Errors.Vault__ProtocolPaused.selector);
        vault.fulfillEpoch();
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.addDepth(idA, SMALL, 1, type(uint160).max);
        vm.expectRevert(Errors.Core__DepthDuringEligibleEpoch.selector);
        keeper.removeDepth(idA, ONE_USDC_IN_WAD);

        meta.pause(true, bytes32(0), 0);
        for (uint256 i = 0; i < MAX_STRIKES && vault.eligibleUnstruckEpoch(); i++) {
            vault.fulfillEpoch();
        }
        assertFalse(vault.eligibleUnstruckEpoch(), "the epoch is struck after the release");
        keeper.addDepth(idA, SMALL, 1, type(uint160).max);
    }

    /// @dev A currency pause does not reach the vault: the queued epoch is struck inside it, so the depth doors keep
    /// running
    function test_currencyPause_aQueuedEpochStillStrikesSoTheDepthDoorsRun() public {
        _queueARedeemOfTheLp();
        meta.pause(false, idA, meta.pauseMax());
        vm.warp(block.timestamp + QUEUE_WAIT);
        assertLt(block.timestamp, meta.pausedUntilOf(idA), "not vacuous: still inside the pause");
        assertTrue(vault.eligibleUnstruckEpoch(), "the queued epoch is eligible and unpriced");

        for (uint256 i = 0; i < MAX_STRIKES && vault.eligibleUnstruckEpoch(); i++) {
            vault.fulfillEpoch();
        }
        assertFalse(vault.eligibleUnstruckEpoch(), "the epoch is struck inside the currency pause");
        keeper.addDepth(idA, SMALL, 1, type(uint160).max);
    }

    /// @dev The Curator's three doors for a silent venue run under every pause. Under a global pause and under a
    /// currency pause each reaches its own check on a venue the core never listed, so no pause gate stands in front
    /// of it, and a Guardian pause cannot hold up a write-down
    function test_pause_theSilentVenueDoorsReachTheirOwnChecks() public {
        bytes4 notListed = bytes4(keccak256("AYC__NotListed(address)"));
        bytes4 notRetired = bytes4(keccak256("AYC__NotRetired(address)"));
        address venue = address(0xBEEF);

        handler.pause(0, 2);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is stopped");
        _assertTheSilentVenueDoorsReachTheirOwnChecks(venue, notListed, notRetired);

        handler.pause(0, 0);
        handler.pause(1, 2);
        assertTrue(_isPaused(meta, idA), "not vacuous: the first currency is stopped");
        _assertTheSilentVenueDoorsReachTheirOwnChecks(venue, notListed, notRetired);
    }

    function _assertTheSilentVenueDoorsReachTheirOwnChecks(address venue, bytes4 notListed, bytes4 notRetired)
        internal
    {
        vm.startPrank(address(handler));
        vm.expectRevert(abi.encodeWithSelector(notListed, venue));
        keeper.writeDown(venue, 0, keccak256("matrix"));
        vm.expectRevert(abi.encodeWithSelector(notListed, venue));
        meta.forceDelistAdapter(venue);
        vm.expectRevert(abi.encodeWithSelector(notRetired, venue));
        meta.recoverRetiredVenue(venue);
        vm.stopPrank();
    }

    /// @dev Any script of pauses, releases, time and calls keeps every door in its class, and no handler call
    /// reverts. The same property as the campaign, over short scripts the fuzzer shrinks
    /// @dev Unoptimized, 1,000 runs took 2.15 seconds, so the default profile is capped at 25.
    /// forge-config: default.fuzz.runs = 25
    /// forge-config: pr.fuzz.runs = 25
    /// forge-config: ci.fuzz.runs = 50
    function test_fuzz_anyScriptKeepsEveryDoorInItsClass(uint256 seed) public {
        for (uint256 i = 0; i < FUZZ_STEPS; i++) {
            uint256 draw = uint256(keccak256(abi.encode(seed, i)));
            uint256 op = draw % 5;
            if (op == 0) handler.pause(draw >> 8, draw >> 40);
            else if (op == 1) handler.warp(draw >> 8);
            else if (op == 2) handler.door(draw >> 8, draw >> 40);
            else if (op == 3) handler.closeB(draw >> 8);
            else handler.terminateAtDoor(draw >> 8);
        }
        assertEq(handler.violations(), 0, handler.firstViolation());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Helpers                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The depositor asks to redeem a tenth of its shares. The vault's epoch is two days and its cooldown one, so
    /// the request turns eligible within `QUEUE_WAIT`.
    function _queueARedeemOfTheLp() internal {
        uint256 shares = vault.balanceOf(lp) / 10;
        assertGt(shares, 0, "not vacuous: the depositor holds shares");
        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        assertFalse(vault.eligibleUnstruckEpoch(), "not vacuous: nothing is eligible at once");
    }

    /// @dev Pauses for one day under `scopeSeed` (zero is the protocol, one the first currency), then tries `door`
    /// on the first currency inside the pause, one second before the deadline and on it
    function _assertExclusiveAtTheDeadline(PauseMatrixHandler.Door door, uint256 scopeSeed) internal {
        uint256 d = uint256(door);
        handler.pause(scopeSeed, 2);
        uint256 until = scopeSeed == 0 ? meta.pausedUntil() : meta.pausedUntilOf(idA);
        assertGt(until, block.timestamp, "not vacuous: the pause stands");
        uint256 refusedBefore = handler.refused(d);
        uint256 ranBefore = handler.ran(d);

        handler.attempt(door, 0);
        vm.warp(until - 1);
        handler.attempt(door, 0);
        assertEq(handler.refused(d), refusedBefore + 2, "refused inside the pause and one second before the deadline");
        assertEq(handler.ran(d), ranBefore, "it did not run before the deadline");

        vm.warp(until);
        handler.attempt(door, 0);
        assertEq(handler.refused(d), refusedBefore + 2, "not refused on the deadline");
        assertEq(handler.ran(d), ranBefore + 1, "and it ran");
        assertEq(handler.violations(), 0, handler.firstViolation());
    }

    function _runAll(uint256 index) internal {
        for (uint256 d = 0; d < DOORS; d++) {
            handler.attempt(PauseMatrixHandler.Door(d), index);
        }
    }

    function _ranCounts() internal view returns (uint256[DOORS] memory out) {
        for (uint256 d = 0; d < DOORS; d++) {
            out[d] = handler.ran(d);
        }
    }

    function _refusedCounts() internal view returns (uint256[DOORS] memory out) {
        for (uint256 d = 0; d < DOORS; d++) {
            out[d] = handler.refused(d);
        }
    }

    /// @dev The doors that succeed on a live, unpaused currency in this fixture. The others need a state the scripts do
    /// not build (a matured request, a closed currency, a loss, a listed venue) and are judged for the pause only.
    function _doorsThatRunUnpaused() internal pure returns (PauseMatrixHandler.Door[25] memory doors) {
        doors = [
            PauseMatrixHandler.Door.Swap,
            PauseMatrixHandler.Door.AddLiquidity,
            PauseMatrixHandler.Door.RequestRemoveLiquidity,
            PauseMatrixHandler.Door.SweepssAMM,
            PauseMatrixHandler.Door.Expansion,
            PauseMatrixHandler.Door.Contraction,
            PauseMatrixHandler.Door.ClaimRent,
            PauseMatrixHandler.Door.EnforceTermination,
            PauseMatrixHandler.Door.VaultDeposit,
            PauseMatrixHandler.Door.VaultMint,
            PauseMatrixHandler.Door.VaultRequestRedeem,
            PauseMatrixHandler.Door.VaultRollOpenEpoch,
            PauseMatrixHandler.Door.VaultFund,
            PauseMatrixHandler.Door.VaultClearDust,
            PauseMatrixHandler.Door.VaultSetFees,
            PauseMatrixHandler.Door.VaultSetOperator,
            PauseMatrixHandler.Door.VaultSetEpochTiming,
            PauseMatrixHandler.Door.AddDepth,
            PauseMatrixHandler.Door.PushToHub,
            PauseMatrixHandler.Door.PullFromHub,
            PauseMatrixHandler.Door.DeployHubToHeadroom,
            PauseMatrixHandler.Door.CollectManagerFee,
            PauseMatrixHandler.Door.PutFloat,
            PauseMatrixHandler.Door.DrawFloat,
            PauseMatrixHandler.Door.MarkYield
        ];
    }

    /// @dev The role doors and wind-down doors that run under every pause
    function _roleDoorsThatRun() internal pure returns (PauseMatrixHandler.Door[11] memory doors) {
        doors = [
            PauseMatrixHandler.Door.AddDepth,
            PauseMatrixHandler.Door.PushToHub,
            PauseMatrixHandler.Door.PullFromHub,
            PauseMatrixHandler.Door.DeployHubToHeadroom,
            PauseMatrixHandler.Door.CollectManagerFee,
            PauseMatrixHandler.Door.PutFloat,
            PauseMatrixHandler.Door.DrawFloat,
            PauseMatrixHandler.Door.MarkYield,
            PauseMatrixHandler.Door.ConvertExcessHeadroom,
            PauseMatrixHandler.Door.CosignTermination,
            PauseMatrixHandler.Door.SyncTheta
        ];
    }
}
