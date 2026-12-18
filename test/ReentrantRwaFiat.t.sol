// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentryFixture} from "test/utils/ReentryFixture.sol";
import {DoorProbe, SsammSeller} from "test/utils/HostileFiat.sol";
import {CoreCaller} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";

/// @dev Records what the core and the vault say inside the Permit2 window, and tries to deposit there.
contract WindowProbe {
    MetaVifi internal immutable metaVifi;
    VifiUSDC internal immutable vault;
    IERC20 internal immutable usdc;

    uint256 public constant DEPOSIT = 10_000e6;

    uint256 public navLMid;
    uint256 public aUMid;
    uint256 public navMid;
    bool public navReadable;
    uint256 public priceMid;
    uint256 public sharesMid;
    bool public depositOk;
    bytes public depositRevert;

    constructor(MetaVifi metaVifi_, VifiUSDC vault_, IERC20 usdc_) {
        metaVifi = metaVifi_;
        vault = vault_;
        usdc = usdc_;
    }

    function snap() external {
        navLMid = metaVifi.navL();
        aUMid = metaVifi.aU();
        try metaVifi.nav() returns (uint256 n) {
            navMid = n;
            navReadable = true;
        } catch {}
        priceMid = vault.sharePrice();
        usdc.approve(address(vault), type(uint256).max);
        try vault.deposit(DEPOSIT, address(this)) returns (uint256 s) {
            sharesMid = s;
            depositOk = true;
        } catch (bytes memory r) {
            depositRevert = r;
        }
    }
}

/// @notice A hostile rwaFiat runs code inside every door that moves it, and calls every external write of the
/// core and the keeper, and the reads that price a vault share, from there
/// @dev Where a door runs with the core's guard held (the Guarantor doors in their lock), each call refuses with
/// the exact revert its first gate raises and no book moves. Where the guard is free (the keeper's pull before
/// its lock opens), each call does what the same call does right after the door, with the same books.
/// `claimFiat` moves no rwaFiat, so the token cannot run there; its test pins that.
/// The site ranking comes from the review plan on branch `docs/reentrancy-cei-plan`.
abstract contract ReentrantRwaFiatSuite is ReentryFixture {
    /// @dev Whether the core's guard is free or held at the moment the token runs
    enum Window {
        Free,
        Held
    }

    /// @dev What the primary door deposits, so a fuzz can move it
    uint256 internal joinFt = JOIN_FT;
    uint256 internal joinFiat = JOIN_FIAT;

    /// @dev How many reads one run of the token makes, as a payout forwards a capped amount of gas
    uint256 internal readChunk = READ_CHUNK;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Primary doors                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _doJoin() internal {
        vm.prank(guarantor);
        keeper.addLiquidity(id, joinFt, joinFiat, 1);
    }

    function _doClaimBook() internal {
        vm.prank(guarantor);
        keeper.claimBook(id);
    }

    function _doRemove() internal {
        vm.prank(guarantor);
        keeper.removeLiquidity(id, 0, 0);
    }

    function _doSweep() internal {
        keeper.sweepssAMM(id);
    }

    /// @dev Both exits of a book that holds the Issuer and one Guarantor, run to the end. Only the locked row is
    /// left.
    function _exitEveryone() internal {
        _requestExit(issuer);
        _requestExit(guarantor);
        vm.warp(block.timestamp + hookTau + 1);
        vm.prank(issuer);
        keeper.removeLiquidity(id, 0, 0);
        _doRemove();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Window runners                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One door tried from inside the window `primary` opens. The control is the same door run without the
    /// token (held guard: no call at all, since the call must change nothing; free guard: the same call right
    /// after the door). Returns whether the door's call succeeded inside the window.
    function _tryDoor(Window w, address trigger, function() internal primary, Door memory door)
        internal
        returns (bool succeeded)
    {
        DoorControl memory control = _control(w, primary, door);
        uint256 snap = vm.snapshotState();
        uint256 callsBefore = probe.calls();
        fiat.arm(address(probe), abi.encodeCall(DoorProbe.attempt, (door.target, door.data)), trigger);
        primary();
        assertEq(fiat.fired(), 1, string.concat(door.name, ": the token ran once"));
        assertEq(probe.calls(), callsBefore + 1, string.concat(door.name, ": the probe made its call"));
        _assertInside(w, door, control);
        succeeded = probe.ok();
        vm.revertToState(snap);
    }

    /// @dev What the door and the books look like with no token in the way
    struct DoorControl {
        bool ok;
        bytes ret;
        Ledger books;
    }

    function _control(Window w, function() internal primary, Door memory door) internal returns (DoorControl memory c) {
        uint256 snap = vm.snapshotState();
        primary();
        if (w == Window.Free) probe.attempt(door.target, door.data);
        c = DoorControl({ok: probe.ok(), ret: probe.ret(), books: _books(address(0))});
        vm.revertToState(snap);
    }

    function _assertInside(Window w, Door memory door, DoorControl memory control) internal {
        if (w == Window.Held) {
            assertFalse(probe.ok(), string.concat(door.name, ": refused inside the door"));
            assertEq(probe.ret(), door.heldRevert, string.concat(door.name, ": the first gate's revert"));
        } else {
            assertEq(probe.ok(), control.ok, string.concat(door.name, ": same outcome as the call after the door"));
            assertEq(probe.ret(), control.ret, string.concat(door.name, ": same return as the call after the door"));
        }
        _assertSameBooks(_books(address(0)), control.books, door.name);
    }

    /// @dev Every door of the core and the keeper, one after another, each from a fresh state of the same window
    function _sweepDoors(Window w, address trigger, function() internal primary) internal returns (uint256 ran) {
        Door[] memory ds = _doors(address(probe));
        uint256 succeeded = 0;
        for (uint256 i = 0; i < ds.length; i++) {
            if (_tryDoor(w, trigger, primary, ds[i])) succeeded++;
        }
        ran = ds.length;
        if (w == Window.Held) assertEq(succeeded, 0, "no door runs while the guard is held");
        else assertGt(succeeded, 0, "not vacuous: some doors do run in the open window");
    }

    /// @dev The reads made inside the window, against the same reads right after the door. Reads that carry
    /// nonReentrantView must refuse while the guard is held.
    function _checkReads(Window w, address trigger, function() internal primary, string[] memory preNames, bool allPre)
        internal
    {
        ReadSet memory rs = _reads(guarantor);
        DoorProbe.Call[] memory cs = _calls(rs);

        ReadExpectation memory e;
        // Scoped so the coverage build, which compiles without via_ir, keeps trigger in reach in the loop below.
        {
            uint256 s1 = vm.snapshotState();
            probe.batch(cs);
            ReadOutcome memory pre = _collect(rs.n);
            primary();
            probe.batch(cs);
            ReadOutcome memory fin = _collect(rs.n);
            vm.revertToState(s1);
            if (allPre) assertGt(_moved(pre, fin), 0, "the door moves some read, so the comparison is not empty");

            e = ReadExpectation({
                pre: pre, fin: fin, held: w == Window.Held, allPre: allPre, preNames: preNames, transients: _none()
            });
        }
        // A payout forwards a capped amount of gas to the token, so the reads go in small batches.
        for (uint256 from = 0; from < rs.n; from += readChunk) {
            uint256 to = from + readChunk < rs.n ? from + readChunk : rs.n;
            uint256 snap = vm.snapshotState();
            fiat.arm(address(probe), abi.encodeCall(DoorProbe.batch, (_slice(cs, from, to))), trigger);
            primary();
            assertEq(fiat.fired(), 1, "the token ran once");
            _compareReads(rs, from, _collect(to - from), e);
            vm.revertToState(snap);
        }
    }

    function _none() internal pure returns (string[] memory) {
        return new string[](0);
    }

    /// @dev The ssAMM books the deposit has settled but not yet credited to the depositor
    function _creditPending() internal pure returns (string[] memory names) {
        names = new string[](2);
        names[0] = "hook.totalShares";
        names[1] = "hook.shares";
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Permit2 pull and payout                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev What the vault charges inside the window against what it charges once genesis is done.
    function test_permit2Window_vaultPriceMatchesTheFinalPrice() public {
        WindowProbe windowProbe = new WindowProbe(metaVifi, vault, IERC20(Addresses.USDC));
        fundUSDC(address(windowProbe), windowProbe.DEPOSIT());
        ViFiFactory.CurrencyParams memory p = _params();
        VifiKeeper.IssuerPermit memory permit = _fundIssuer(p);

        fiat.arm(address(windowProbe), abi.encodeCall(WindowProbe.snap, ()), address(metaVifi));
        keeper.createCurrency(p, permit);
        assertEq(fiat.fired(), 1, "the hostile token ran inside the pull");

        uint256 navLAfter = metaVifi.navL();
        uint256 priceAfter = vault.sharePrice();
        assertEq(windowProbe.navLMid(), navLAfter, "navL inside the pull is the final navL");
        assertEq(windowProbe.priceMid(), priceAfter, "so is the share price");
        assertFalse(windowProbe.depositOk(), "a vault deposit cannot run inside the keeper's lock");
        assertEq(
            windowProbe.depositRevert(),
            abi.encodeWithSelector(IPoolManager.AlreadyUnlocked.selector),
            "it reverts on the nested unlock"
        );
    }

    /// @dev A hostile token sells rwaFiat into the ssAMM from inside a Guarantor's payout, after the
    /// shares burn and the reserves fall and before the second leg is paid. The same sale after the
    /// door is the control. Output, reserves, theta, the payout and the books must match.
    function test_ssammSwapInsideAPayout_matchesTheSwapAfterIt() public {
        _createCurrency();
        _fund(guarantor);
        _join();
        _requestExit(guarantor);
        vm.warp(block.timestamp + hookTau + 1);
        _checkSale(_doRemove, guarantor, "swap inside the payout");
    }

    /// @dev The same sale from inside a sweep's payout to the Issuer, with a donation to sweep
    function test_sweepssAMM_ssammSwapInsideThePayout_matchesTheSwapAfterIt() public {
        _createCurrency();
        fiat.mint(address(hook), 777);
        _checkSale(_doSweep, issuer, "swap inside the sweep");
    }

    /// @dev A sale of rwaFiat from a token's callback inside the door, against the same sale in a lock of its own
    /// right after the door. The door's own payout is part of the books compared.
    function _checkSale(function() internal primary, address trigger, string memory label) internal {
        SsammSeller seller = new SsammSeller(IPoolManager(Addresses.POOL_MANAGER), metaVifi);
        fiat.mint(address(seller), 50e6);
        uint256 snap = vm.snapshotState();

        fiat.arm(address(seller), abi.encodeCall(SsammSeller.inOpenLock, (id, 5e6)), trigger);
        primary();
        assertEq(fiat.fired(), 1, string.concat(label, ": the token ran inside the door"));
        SaleView memory inside = _saleView(seller);

        vm.revertToState(snap);

        primary();
        seller.inOwnLock(id, 5e6);
        _assertSameSale(inside, _saleView(seller), label);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Every door, per site                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The keeper pulls the Guarantor's rwaFiat before it opens its lock, so the core's guard is free and
    /// the PoolManager is locked
    function test_addLiquidity_hostileFiatInTheKeeperPull_everyDoorMatchesTheCallAfterIt() public {
        _createCurrency();
        _fund(guarantor);
        uint256 ran = _sweepDoors(Window.Free, address(metaVifi), _doJoin);
        assertEq(ran, CORE_GUARDED_DOORS + CORE_OTHER_DOORS + KEEPER_DOORS, "every door was tried");
    }

    /// @dev The hook settles the Guarantor's rwaFiat into the PoolManager inside the keeper's lock and the
    /// core's guard
    function test_addLiquidity_hostileFiatInTheSettle_everyDoorRefuses() public {
        _createCurrency();
        _fund(guarantor);
        uint256 ran = _sweepDoors(Window.Held, Addresses.POOL_MANAGER, _doJoin);
        assertEq(ran, CORE_GUARDED_DOORS + CORE_OTHER_DOORS + KEEPER_DOORS, "every door was tried");
    }

    /// @dev Any deposit size, any door: the door refuses
    function _fuzzSettleDoor(uint256 ftAmount, uint256 doorSeed) internal {
        joinFt = bound(ftAmount, 10e18, GUARANTOR_FT);
        joinFiat = joinFt / 1e12;
        _createCurrency();
        _fund(guarantor);
        Door[] memory ds = _doors(address(probe));
        bool succeeded = _tryDoor(Window.Held, Addresses.POOL_MANAGER, _doJoin, ds[bound(doorSeed, 0, ds.length - 1)]);
        assertFalse(succeeded, "the door refused");
    }

    function test_claimBook_hostileFiatInThePayout_everyDoorRefuses() public {
        _createCurrency();
        _fund(guarantor);
        _join();
        _terminate();
        uint256 ran = _sweepDoors(Window.Held, guarantor, _doClaimBook);
        assertEq(ran, CORE_GUARDED_DOORS + CORE_OTHER_DOORS + KEEPER_DOORS, "every door was tried");
    }

    function test_removeLiquidity_hostileFiatInThePayout_everyDoorRefuses() public {
        _createCurrency();
        _fund(guarantor);
        _join();
        _requestExit(guarantor);
        vm.warp(block.timestamp + hookTau + 1);
        uint256 ran = _sweepDoors(Window.Held, guarantor, _doRemove);
        assertEq(ran, CORE_GUARDED_DOORS + CORE_OTHER_DOORS + KEEPER_DOORS, "every door was tried");
    }

    /// @dev Once everyone has left, the sweep pays the locked row's reserves out of the PoolManager's claims
    function test_sweepssAMM_hostileFiatInTheReservePayout_everyDoorRefuses() public {
        _createCurrency();
        _fund(guarantor);
        _join();
        _exitEveryone();
        assertEq(hook.totalShares(), SSAMM_MINIMUM_LIQUIDITY, "only the locked row is left");
        uint256 ran = _sweepDoors(Window.Held, issuer, _doSweep);
        assertEq(ran, CORE_GUARDED_DOORS + CORE_OTHER_DOORS + KEEPER_DOORS, "every door was tried");
    }

    /// @dev A donation to the hook is paid to the Issuer by a plain transfer
    function test_sweepssAMM_hostileFiatHeldByTheHook_everyDoorRefuses() public {
        _createCurrency();
        fiat.mint(address(hook), 777);
        uint256 ran = _sweepDoors(Window.Held, issuer, _doSweep);
        assertEq(ran, CORE_GUARDED_DOORS + CORE_OTHER_DOORS + KEEPER_DOORS, "every door was tried");
    }

    /// @dev `claimFiat` burns the holder's FT and pays USDC. It moves no rwaFiat, so a token armed for any
    /// transfer never runs
    function test_claimFiat_noRwaFiatMoves_hostileFiatNeverRuns() public {
        _createCurrency();
        CoreCaller caller = new CoreCaller(Addresses.POOL_MANAGER, address(metaVifi));
        address holder = makeAddr("holder");
        fundUSDC(address(caller), 10_000e6);
        uint256 ftOut = caller.expand(id, -int256(10_000e6), holder);
        assertGt(ftOut, 0, "the holder owns FT");
        _terminate();
        fiat.armAny(
            address(probe),
            abi.encodeCall(
                DoorProbe.attempt, (address(metaVifi), abi.encodeCall(MetaVifi.claimRent, (id, address(probe))))
            )
        );

        vm.prank(holder);
        uint256 usdcOut = metaVifi.claimFiat(id, ftOut / 2);

        assertGt(usdcOut, 0, "the claim paid");
        assertEq(fiat.fired(), 0, "the token never ran");
        assertEq(probe.calls(), 0, "and the probe made no call");
        assertEq(IERC20(Addresses.USDC).balanceOf(holder), usdcOut, "the holder holds what was paid");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Reads inside the window                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_addLiquidity_readsInTheKeeperPull_matchTheReadsAfterIt() public {
        _createCurrency();
        _fund(guarantor);
        _checkReads(Window.Free, address(metaVifi), _doJoin, _none(), true);
    }

    function test_addLiquidity_readsInTheSettle_matchTheReadsAfterIt() public {
        _createCurrency();
        _fund(guarantor);
        _checkReads(Window.Held, Addresses.POOL_MANAGER, _doJoin, _creditPending(), false);
    }

    function test_claimBook_readsInThePayout_matchTheReadsAfterIt() public {
        _createCurrency();
        _fund(guarantor);
        _join();
        _terminate();
        _checkReads(Window.Held, guarantor, _doClaimBook, _none(), false);
    }

    function test_removeLiquidity_readsInThePayout_matchTheReadsAfterIt() public {
        _createCurrency();
        _fund(guarantor);
        _join();
        _requestExit(guarantor);
        vm.warp(block.timestamp + hookTau + 1);
        // The payout of an exit reaches the token with colder storage, so fewer reads fit the forwarded gas.
        readChunk = 2;
        _checkReads(Window.Held, guarantor, _doRemove, _none(), false);
    }

    function test_sweepssAMM_readsInThePayout_matchTheReadsAfterIt() public {
        _createCurrency();
        fiat.mint(address(hook), 777);
        _checkReads(Window.Held, issuer, _doSweep, _none(), false);
    }
}

/// @notice The suite with the FT as currency0 of the ssAMM
contract ReentrantRwaFiatFtFirstTest is ReentrantRwaFiatSuite {
    function _fiatAddress() internal pure override returns (address) {
        return address(type(uint160).max);
    }

    /// Each run opens a currency and runs one door, about 18M gas, so every profile caps the run count.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 128
    function test_fuzz_addLiquidity_hostileFiatInTheSettle_aDoorRefuses(uint256 ftAmount, uint256 doorSeed) public {
        _fuzzSettleDoor(ftAmount, doorSeed);
    }
}

/// @notice The suite with the FT as currency1 of the ssAMM
contract ReentrantRwaFiatFiatFirstTest is ReentrantRwaFiatSuite {
    function _fiatAddress() internal pure override returns (address) {
        return address(uint160(0xF1A7));
    }

    /// Each run opens a currency and runs one door, about 18M gas, so every profile caps the run count.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 128
    function test_fuzz_addLiquidity_hostileFiatInTheSettle_aDoorRefuses(uint256 ftAmount, uint256 doorSeed) public {
        _fuzzSettleDoor(ftAmount, doorSeed);
    }
}
