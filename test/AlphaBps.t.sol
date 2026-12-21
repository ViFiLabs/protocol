// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {IRent} from "src/interfaces/core/IRent.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";

/// @notice The Curator's setter for a currency's fee split, against a real core: its bounds and refusals, its
/// event, the delay it runs behind, and the fee on each of the four paths that book one (the VARQ entry and exit,
/// the OTC forward and reverse fills), before and after a change
/// @dev One fee-bearing currency at 20 bps, registered at alpha 10_000. The test contract holds every role at no
/// delay, so it makes the immediate calls; a second Curator holds the role behind a two-day delay. The fee of each
/// action is derived from the escrow books, never from the ledgers the split writes, so a split that lost or
/// invented a unit would fail rather than agree with itself
contract AlphaBpsTest is OtcDeskFixture {
    uint256 internal constant WHOLE_BPS = 10_000;
    uint256 internal constant CURATOR_DELAY = 2 days;

    /// @dev Two unequal and nonzero vault shares, so neither bucket can stand in for the other
    uint256 internal constant ALPHA_FIRST = 7_000;
    uint256 internal constant ALPHA_SECOND = 2_500;

    uint256 internal constant ENTRY_USD = 2_000e6;
    uint256 internal constant PRIME_USD = 10_000e6;
    uint256 internal constant FORWARD_USD = 1_000e6;
    uint256 internal constant REVERSE_FIAT = 100_000e18;

    /// @dev One path that books a fee
    enum Path {
        Entry,
        Exit,
        Forward,
        Reverse
    }

    /// @dev The ledgers a fee and its split touch
    struct Books {
        uint256 qU;
        uint256 bU;
        uint256 sU;
        uint256 hU;
        uint256 rent;
    }

    address internal delayedCurator = makeAddr("delayedCurator");
    address internal guardianOnly = makeAddr("guardianOnly");

    function setUp() public override {
        super.setUp();
        governance.grantRole(governance.CURATOR_ROLE(), delayedCurator, uint32(CURATOR_DELAY));
        governance.grantRole(governance.GUARDIAN_ROLE(), guardianOnly, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _books() internal view returns (Books memory b) {
        DataTypes.Currency memory c = meta.currency(id);
        b = Books({qU: c.qU, bU: c.bU, sU: c.sU, hU: c.hU, rent: meta.rentIndex(id)});
    }

    function _liveShares() internal view returns (uint256) {
        return ssAMMHook(address(meta.currency(id).ssammKey.hooks)).totalShares() - SSAMM_MINIMUM_LIQUIDITY;
    }

    /// @dev What the books must show for one fee booked at alphaBps: the vault's share floors, the Guarantors get the
    /// rest, the two sum to the fee, and the rent index rises by the Guarantors' share over the live shares
    function _assertSplit(Books memory before, Books memory after_, uint256 fee, uint256 alphaBps) internal view {
        uint256 alphaShare = Math.mulDiv(fee, alphaBps, WHOLE_BPS);
        uint256 betaShare = fee - alphaShare;
        assertEq(after_.qU - before.qU, alphaShare, "the vault took its share of the fee");
        assertEq(after_.bU - before.bU, betaShare, "the Guarantors took the rest");
        assertEq((after_.qU - before.qU) + (after_.bU - before.bU), fee, "the two shares sum to the fee");
        uint256 rentRise = betaShare == 0 ? 0 : Math.mulDiv(betaShare * USDC_TO_WAD, 1e18, _liveShares());
        assertEq(after_.rent - before.rent, rentRise, "the rent index rose by the Guarantors' share per live share");
    }

    function _assertSameBooks(Books memory a, Books memory b, string memory what) internal pure {
        assertEq(a.qU, b.qU, string.concat(what, ": qU"));
        assertEq(a.bU, b.bU, string.concat(what, ": bU"));
        assertEq(a.sU, b.sU, string.concat(what, ": sU"));
        assertEq(a.hU, b.hU, string.concat(what, ": hU"));
        assertEq(a.rent, b.rent, string.concat(what, ": rentPerShare"));
    }

    /// @dev Gets the path ready: the exit path needs fiat in the router and no path may have a door open it does
    /// not mean to use
    function _prime(Path p) internal {
        if (p == Path.Exit) {
            _nextBlock();
            _buy(PRIME_USD);
        }
    }

    /// @dev Books one fee on `p` and returns it, derived from the escrow books and the amounts that moved. `size`
    /// is the USD for the entry and forward paths and the fiat for the exit and reverse paths
    function _book(Path p, uint256 size) internal returns (uint256 fee) {
        _nextBlock();
        Books memory b0 = _books();
        if (p == Path.Entry) {
            _post(0, 0);
            _buy(size);
            Books memory b1 = _books();
            assertEq(b1.hU, b0.hU, "the entry went through VARQ, not the desk");
            fee = size - (b1.sU - b0.sU);
            assertEq(
                fee, Math.mulDiv(size, GAMMA_20BPS, 1e18, Math.Rounding.Ceil), "the entry fee is gamma of the gross"
            );
        } else if (p == Path.Exit) {
            _post(0, 0);
            uint256 usdcOut = _sell(size);
            Books memory b1 = _books();
            assertEq(b1.hU, b0.hU, "the exit went through VARQ, not the desk");
            fee = (b0.sU - b1.sU) - usdcOut;
        } else if (p == Path.Forward) {
            _post(_street(id) / 2, 0);
            _asRouter(id, size, user, true);
            Books memory b1 = _books();
            assertEq(b1.sU, b0.sU, "the fill came whole from the desk, with no VARQ remainder");
            fee = size - (b1.hU - b0.hU);
            assertEq(
                fee, Math.mulDiv(size, GAMMA_20BPS, 1e18, Math.Rounding.Ceil), "the fill fee is gamma of the gross"
            );
        } else {
            _post(0, _street(id) / 2);
            deal(address(meta.currency(id).ft), address(router), size);
            uint256 usdcOut = router.contraction(id, size, user);
            Books memory b1 = _books();
            assertEq(b1.sU, b0.sU, "the fill came whole from the desk, with no VARQ remainder");
            fee = (b0.hU - b1.hU) - usdcOut;
        }
        assertGt(fee, 0, "not vacuous: a fee was booked");
        _post(0, 0);
    }

    /// @dev The fiat an exit sells: a quarter of what the router holds, so two exits fit
    function _exitSize() internal view returns (uint256) {
        return _ftOf(address(router)) / 4;
    }

    function _sizeFor(Path p) internal view returns (uint256) {
        if (p == Path.Entry) return ENTRY_USD;
        if (p == Path.Exit) return _exitSize();
        if (p == Path.Forward) return FORWARD_USD;
        return REVERSE_FIAT;
    }

    /// @dev The call to schedule, with its target, value and calldata checked against calldata written out here, so a
    /// helper that encoded another function would fail at once
    function _alphaCall(bytes32 ccy, uint256 alphaBps) internal view returns (bytes memory data) {
        SafeBatch.Call[] memory calls = Deploy.setAlphaBpsCall(meta, ccy, alphaBps);
        assertEq(calls.length, 1, "one call");
        assertEq(calls[0].to, address(meta), "aimed at the core");
        assertEq(calls[0].value, 0, "no value");
        data = calls[0].data;
        assertEq(data, abi.encodeWithSelector(MetaVifi.setAlphaBps.selector, ccy, alphaBps), "the call is setAlphaBps");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The role, the delay, the event            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice A delayed Curator calling directly, the Guardian and a stranger are refused with the core's own
    /// error, and nothing moves
    function test_setAlphaBps_refusesEveryCallerButAnImmediateCurator() public {
        address[3] memory callers = [delayedCurator, guardianOnly, makeAddr("stranger")];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert(
                abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, callers[i], MetaVifi.setAlphaBps.selector)
            );
            meta.setAlphaBps(id, ALPHA_FIRST);
        }
        assertEq(meta.currency(id).alphaBps, ALPHA_BPS, "nothing moved");
    }

    /// @notice A scheduled change is refused one second early and lands after the Curator delay, and the event
    /// names the old and the new value
    function test_setAlphaBps_runsBehindTheCuratorDelay() public {
        bytes memory data = _alphaCall(id, ALPHA_FIRST);
        vm.prank(delayedCurator);
        governance.schedule(address(meta), data, 0);
        assertEq(meta.currency(id).alphaBps, ALPHA_BPS, "unchanged while queued");

        vm.warp(vm.getBlockTimestamp() + CURATOR_DELAY - 1);
        vm.prank(delayedCurator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotReady.selector,
                keccak256(abi.encode(delayedCurator, address(meta), data))
            )
        );
        governance.execute(address(meta), data);

        vm.warp(vm.getBlockTimestamp() + 1);
        vm.expectEmit(true, false, false, true, address(meta));
        emit IRent.AlphaBpsSet(id, ALPHA_BPS, ALPHA_FIRST);
        vm.prank(delayedCurator);
        governance.execute(address(meta), data);
        assertEq(meta.currency(id).alphaBps, ALPHA_FIRST, "the split moved after the delay");
    }

    /// @notice The Guardian cancels a queued change, and it can no longer run
    function test_setAlphaBps_theGuardianCancelsItWhileItWaits() public {
        bytes memory data = _alphaCall(id, ALPHA_FIRST);
        vm.prank(delayedCurator);
        governance.schedule(address(meta), data, 0);

        vm.prank(guardianOnly);
        governance.cancel(delayedCurator, address(meta), data);

        vm.warp(vm.getBlockTimestamp() + CURATOR_DELAY);
        vm.prank(delayedCurator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessManager.AccessManagerNotScheduled.selector,
                keccak256(abi.encode(delayedCurator, address(meta), data))
            )
        );
        governance.execute(address(meta), data);
        assertEq(meta.currency(id).alphaBps, ALPHA_BPS, "the veto held");
    }

    /// @notice The event carries the currency, the old value and the new value, and a repeat of the same value
    /// still reports it
    function test_setAlphaBps_emitsTheOldAndTheNewValue() public {
        vm.expectEmit(true, false, false, true, address(meta));
        emit IRent.AlphaBpsSet(id, ALPHA_BPS, ALPHA_FIRST);
        meta.setAlphaBps(id, ALPHA_FIRST);
        assertEq(meta.currency(id).alphaBps, ALPHA_FIRST);

        vm.expectEmit(true, false, false, true, address(meta));
        emit IRent.AlphaBpsSet(id, ALPHA_FIRST, ALPHA_FIRST);
        meta.setAlphaBps(id, ALPHA_FIRST);
    }

    /// @notice A Guardian pause, global or on the currency, leaves the setter running, and a fee booked once the
    /// pause is lifted uses the value set during it
    function test_setAlphaBps_runsUnderAPauseAndTakesEffect() public {
        meta.pause(true, bytes32(0), 1 days);
        assertGt(meta.pausedUntil(), block.timestamp, "not vacuous: the protocol is stopped");
        vm.expectEmit(true, false, false, true, address(meta));
        emit IRent.AlphaBpsSet(id, ALPHA_BPS, ALPHA_FIRST);
        meta.setAlphaBps(id, ALPHA_FIRST);
        assertEq(meta.currency(id).alphaBps, ALPHA_FIRST, "set under the global pause");
        meta.pause(true, bytes32(0), 0);

        meta.pause(false, id, 1 days);
        assertGt(meta.pausedUntilOf(id), block.timestamp, "not vacuous: the currency is stopped");
        meta.setAlphaBps(id, ALPHA_SECOND);
        assertEq(meta.currency(id).alphaBps, ALPHA_SECOND, "set under the currency pause");
        meta.pause(false, id, 0);

        Books memory before = _books();
        uint256 fee = _book(Path.Entry, ENTRY_USD);
        _assertSplit(before, _books(), fee, ALPHA_SECOND);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The bounds and the refusals               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Both edges pass, and the highest and the lowest value are the whole fee to one side
    function test_setAlphaBps_acceptsBothEdges() public {
        meta.setAlphaBps(id, 0);
        assertEq(meta.currency(id).alphaBps, 0, "all to the Guarantors");
        meta.setAlphaBps(id, WHOLE_BPS);
        assertEq(meta.currency(id).alphaBps, WHOLE_BPS, "all to the vault");
    }

    function test_setAlphaBps_refusesOneAboveTheCap() public {
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__AlphaBpsAboveMax.selector, WHOLE_BPS + 1, WHOLE_BPS));
        meta.setAlphaBps(id, WHOLE_BPS + 1);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__AlphaBpsAboveMax.selector, type(uint256).max, WHOLE_BPS));
        meta.setAlphaBps(id, type(uint256).max);
        assertEq(meta.currency(id).alphaBps, ALPHA_BPS, "nothing moved");
    }

    function test_setAlphaBps_refusesAnUnknownCurrency() public {
        bytes32 unknown = keccak256("XXX");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, unknown));
        meta.setAlphaBps(unknown, ALPHA_FIRST);
    }

    function test_setAlphaBps_refusesATerminatedCurrency() public {
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "not vacuous: the currency is closed");

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id));
        meta.setAlphaBps(id, ALPHA_FIRST);
    }

    /// @notice The split is per currency: moving one leaves another's alone
    function test_setAlphaBps_movesOnlyTheNamedCurrency() public {
        rateSource = _gateFor("NGNB");
        _fillFloat(GENESIS_FLOAT);
        bytes32 other = _createCurrency("NGNB", PROVISION, GAMMA_20BPS, ALPHA_BPS);
        meta.setAlphaBps(id, ALPHA_FIRST);
        assertEq(meta.currency(id).alphaBps, ALPHA_FIRST);
        assertEq(meta.currency(other).alphaBps, ALPHA_BPS, "the other currency keeps its split");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          A fee before the change and a fee after it        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Books a fee at ALPHA_FIRST and one at ALPHA_SECOND on `p`. The change rewrites no ledger; each fee
    /// takes the split set when it was booked; and the buckets hold the two splits side by side
    function _regression(Path p) internal {
        _prime(p);
        Books memory start = _books();

        meta.setAlphaBps(id, ALPHA_FIRST);
        _assertSameBooks(start, _books(), "the setter rewrote no ledger");
        uint256 feeFirst = _book(p, _sizeFor(p));
        Books memory afterFirst = _books();
        _assertSplit(start, afterFirst, feeFirst, ALPHA_FIRST);

        meta.setAlphaBps(id, ALPHA_SECOND);
        _assertSameBooks(afterFirst, _books(), "the second change rewrote no ledger");
        uint256 feeSecond = _book(p, _sizeFor(p));
        Books memory afterSecond = _books();
        _assertSplit(afterFirst, afterSecond, feeSecond, ALPHA_SECOND);

        uint256 oldRule = Math.mulDiv(feeSecond, ALPHA_FIRST, WHOLE_BPS);
        uint256 newRule = Math.mulDiv(feeSecond, ALPHA_SECOND, WHOLE_BPS);
        assertTrue(oldRule != newRule, "not vacuous: the two splits book different amounts");
        assertEq(
            afterSecond.qU - start.qU,
            Math.mulDiv(feeFirst, ALPHA_FIRST, WHOLE_BPS) + newRule,
            "the first fee kept its split in the bucket"
        );
    }

    function test_alphaSplit_theVarqEntryKeepsThePastFeeAndUsesTheNewSplit() public {
        _regression(Path.Entry);
    }

    function test_alphaSplit_theVarqExitKeepsThePastFeeAndUsesTheNewSplit() public {
        _regression(Path.Exit);
    }

    function test_alphaSplit_theOtcForwardFillKeepsThePastFeeAndUsesTheNewSplit() public {
        _regression(Path.Forward);
    }

    function test_alphaSplit_theOtcReverseFillKeepsThePastFeeAndUsesTheNewSplit() public {
        _regression(Path.Reverse);
    }

    /// @notice The whole fee to the Guarantors at zero and to the vault at the cap, on the entry path
    function test_alphaSplit_zeroSendsTheWholeFeeToTheGuarantorsAndTheCapToTheVault() public {
        Books memory b0 = _books();
        meta.setAlphaBps(id, 0);
        uint256 fee = _book(Path.Entry, ENTRY_USD);
        Books memory b1 = _books();
        assertEq(b1.qU, b0.qU, "the vault took nothing");
        assertEq(b1.bU - b0.bU, fee, "the Guarantors took the whole fee");
        assertGt(b1.rent, b0.rent, "and the rent index rose");

        meta.setAlphaBps(id, WHOLE_BPS);
        fee = _book(Path.Entry, ENTRY_USD);
        Books memory b2 = _books();
        assertEq(b2.qU - b1.qU, fee, "the vault took the whole fee");
        assertEq(b2.bU, b1.bU, "the Guarantors took nothing");
        assertEq(b2.rent, b1.rent, "and the rent index held");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Bounded fuzz per path                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One fee on `p` at any split, the entry and the exit also at any size: the vault's share, the
    /// Guarantors' share and the rent rise are exactly what the split says, and the shares sum to the fee with no
    /// dust. The fee is derived from the escrow books inside _book
    function _fuzzPath(Path p, uint256 alphaBps, uint256 sizeSeed) internal {
        alphaBps = bound(alphaBps, 0, WHOLE_BPS);
        _prime(p);
        uint256 size;
        if (p == Path.Entry) {
            size = bound(sizeSeed, 1e6, 5_000e6);
        } else if (p == Path.Exit) {
            size = bound(sizeSeed, 1e18, _ftOf(address(router)));
        } else if (p == Path.Forward) {
            size = bound(sizeSeed, 1e6, 100e6);
        } else {
            size = bound(sizeSeed, 1_000e18, 100_000e18);
        }
        meta.setAlphaBps(id, alphaBps);
        Books memory before = _books();
        uint256 fee = _book(p, size);
        _assertSplit(before, _books(), fee, alphaBps);
    }

    /// @dev Unoptimized, 1,000 runs took 2.34 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_setAlphaBps_theEntryFeeSplitsWithNoDust(uint256 alphaBps, uint256 size) public {
        _fuzzPath(Path.Entry, alphaBps, size);
    }

    /// @dev Unoptimized, 1,000 runs took 3.22 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_setAlphaBps_theExitFeeSplitsWithNoDust(uint256 alphaBps, uint256 size) public {
        _fuzzPath(Path.Exit, alphaBps, size);
    }

    /// @dev Unoptimized, 1,000 runs took 2.41 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_setAlphaBps_theForwardFillFeeSplitsWithNoDust(uint256 alphaBps, uint256 size) public {
        _fuzzPath(Path.Forward, alphaBps, size);
    }

    /// @dev Unoptimized, 1,000 runs took 2.31 seconds, so the default profile is capped at 128.
    /// forge-config: default.fuzz.runs = 128
    function test_fuzz_setAlphaBps_theReverseFillFeeSplitsWithNoDust(uint256 alphaBps, uint256 size) public {
        _fuzzPath(Path.Reverse, alphaBps, size);
    }
}
