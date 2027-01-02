// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {ReentryFixture} from "test/utils/ReentryFixture.sol";
import {DoorProbe, SsammSeller} from "test/utils/HostileFiat.sol";
import {ReentrantCoreCaller} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice A direct caller of `expansion` and `contraction` runs code inside its own `varqCallback`, with the
/// core's guard held and the caller's own lock open, and calls every external write of the core and the keeper,
/// and the reads that price a vault share, from there
/// @dev Each call refuses with the exact revert its first gate raises and no book moves. A swap into the ssAMM is
/// not a core door: it runs, and leaves the same books as the same swap after the door. The reads that carry
/// `nonReentrantView` refuse. The unguarded reads of the core and the lens answer with a mid-door value, listed
/// in `_expansionTransients` and `_contractionTransients`.
abstract contract ReentrantVarqCallbackSuite is ReentryFixture {
    uint256 internal constant EXPAND_IN = 10_000e6; // 6d
    uint256 internal constant SELL_IN = 5e6; // 6d
    /// @dev USDC in for a mint whose whole exit is larger than the genesis headroom
    uint256 internal constant LARGE_IN = 100_000e6; // 6d

    ReentrantCoreCaller internal caller;
    address internal recipient = makeAddr("recipient");
    uint256 internal expandIn = EXPAND_IN;
    uint256 internal contractIn;

    /// @dev The currency, and a caller that holds USDC for expansions and FT for contractions
    function _prepare() internal {
        _createCurrency();
        caller = new ReentrantCoreCaller(Addresses.POOL_MANAGER, address(metaVifi));
        fundUSDC(address(caller), 4 * EXPAND_IN);
        uint256 ftBought = caller.expand(id, -int256(EXPAND_IN), address(caller));
        assertGt(ftBought, 0, "the caller holds FT");
        contractIn = ftBought / 2;
    }

    function _run(bool expanding) internal returns (uint256 out) {
        out = expanding
            ? caller.expand(id, -int256(expandIn), recipient)
            : caller.contract_(id, -int256(contractIn), recipient);
    }

    /// @dev One door tried from inside the callback, against the same door run without a callback call
    function _tryDoor(bool expanding, Door memory door) internal {
        uint256 s1 = vm.snapshotState();
        uint256 controlOut = _run(expanding);
        Ledger memory control = _books(address(caller));
        vm.revertToState(s1);

        uint256 s2 = vm.snapshotState();
        caller.arm(door.target, door.data);
        uint256 out = _run(expanding);
        assertTrue(caller.reentered(), string.concat(door.name, ": the callback ran the call"));
        assertFalse(caller.succeeded(), string.concat(door.name, ": refused inside the callback"));
        assertEq(caller.returned(), door.heldRevert, string.concat(door.name, ": the first gate's revert"));
        assertEq(out, controlOut, string.concat(door.name, ": same output"));
        _assertSameBooks(_books(address(caller)), control, door.name);
        vm.revertToState(s2);
    }

    function _sweepDoors(bool expanding) internal {
        Door[] memory ds = _doors(address(caller));
        for (uint256 i = 0; i < ds.length; i++) {
            _tryDoor(expanding, ds[i]);
        }
        assertEq(ds.length, CORE_GUARDED_DOORS + CORE_OTHER_DOORS + KEEPER_DOORS, "every door was tried");
    }

    /// @dev A sale of rwaFiat into the ssAMM from inside the callback, against the same sale in a lock of its own
    /// after the door
    function _checkSwap(bool expanding) internal {
        SsammSeller seller = new SsammSeller(IPoolManager(Addresses.POOL_MANAGER), metaVifi);
        fiat.mint(address(seller), 4 * SELL_IN);
        uint256 snap = vm.snapshotState();

        caller.arm(address(seller), abi.encodeCall(SsammSeller.inOpenLock, (id, SELL_IN)));
        uint256 outA = _run(expanding);
        assertTrue(caller.reentered(), "the callback ran the sale");
        SaleView memory inside = _saleView(seller);

        vm.revertToState(snap);

        assertEq(_run(expanding), outA, "same door output");
        seller.inOwnLock(id, SELL_IN);
        _assertSameSale(inside, _saleView(seller), "sale inside the callback");
    }

    /// @dev The reads made inside the callback against the same reads right after the door. The reads listed in
    /// `transients` return a value that is neither the one from before the door nor the final one.
    function _checkReads(bool expanding, string[] memory transients) internal {
        ReadSet memory rs = _reads(address(caller));
        DoorProbe.Call[] memory cs = _calls(rs);

        uint256 s1 = vm.snapshotState();
        probe.batch(cs);
        ReadOutcome memory pre = _collect(rs.n);
        _run(expanding);
        probe.batch(cs);
        ReadOutcome memory fin = _collect(rs.n);
        vm.revertToState(s1);

        uint256 s2 = vm.snapshotState();
        caller.arm(address(probe), abi.encodeCall(DoorProbe.batch, (cs)));
        _run(expanding);
        assertTrue(caller.reentered(), "the callback ran the reads");
        ReadExpectation memory e =
            ReadExpectation({pre: pre, fin: fin, held: true, allPre: false, preNames: _none(), transients: transients});
        _compareReads(rs, 0, _collect(rs.n), e);
        vm.revertToState(s2);
    }

    function _none() internal pure returns (string[] memory) {
        return new string[](0);
    }

    /// @dev The unguarded reads that sum the USDC the core holds against the books: inside the callback the books
    /// have taken the caller's USDC in and the core's balance has not
    function _expansionTransients() internal pure returns (string[] memory names) {
        names = new string[](4);
        names[0] = "core.maxDraw";
        names[1] = "core.deployableFloat";
        names[2] = "lens.unreservedFloat";
        names[3] = "lens.realizationShare";
    }

    /// @dev The unguarded reads of the exiting currency's books and of the NAV: inside the callback the vpAMM
    /// position has left and part of the books has moved
    function _contractionTransients() internal pure returns (string[] memory names) {
        names = new string[](10);
        names[0] = "core.navL";
        names[1] = "core.deployableFloat";
        names[2] = "core.currency";
        names[3] = "core.residualDepth";
        names[4] = "lens.bufferFloor";
        names[5] = "lens.books";
        names[6] = "lens.cU";
        names[7] = "lens.rr";
        names[8] = "lens.liquidCapacity";
        names[9] = "lens.realizationShare";
    }

    /// @dev One read of the core made by the callback, against the same read before the door and right after it
    function _readAround(bool expanding, bytes memory data)
        internal
        returns (uint256 before, uint256 inside, uint256 after_)
    {
        before = _readNow(data);
        caller.arm(address(probe), abi.encodeCall(DoorProbe.attempt, (address(metaVifi), data)));
        _run(expanding);
        assertTrue(caller.reentered(), "the callback ran the read");
        assertTrue(probe.ok(), "and the read answered");
        inside = abi.decode(probe.ret(), (uint256));
        after_ = _readNow(data);
    }

    function _readNow(bytes memory data) internal view returns (uint256) {
        (bool ok, bytes memory ret) = address(metaVifi).staticcall(data);
        assertTrue(ok, "the read answered");
        return abi.decode(ret, (uint256));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          expansion                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_expansion_varqCallbackCallsEveryDoor_everyDoorRefuses() public {
        _prepare();
        _sweepDoors(true);
    }

    /// @dev Any input size, any door
    function _fuzzExpansionDoor(uint256 usdcIn, uint256 doorSeed) internal {
        _prepare();
        expandIn = bound(usdcIn, 1e6, 2 * EXPAND_IN);
        Door[] memory ds = _doors(address(caller));
        _tryDoor(true, ds[bound(doorSeed, 0, ds.length - 1)]);
    }

    function test_expansion_ssammSwapInTheCallback_matchesTheSwapAfterIt() public {
        _prepare();
        _checkSwap(true);
    }

    function test_expansion_readsInTheCallback_matchTheReadsAfterIt() public {
        _prepare();
        _checkReads(true, _expansionTransients());
    }

    /// @dev The books have taken the caller's USDC in, the core's own balance has not yet: `maxDraw` reads low by
    /// that amount and is back to its value from before once the lock closes
    function test_expansion_maxDrawInTheCallback_isLowByTheUsdcStillToPay() public {
        _prepare();
        (uint256 before, uint256 inside, uint256 after_) = _readAround(true, abi.encodeCall(MetaVifi.maxDraw, ()));
        assertEq(inside, before - expandIn, "low by the amount the caller still has to pay");
        assertEq(after_, before, "back to its value from before");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         contraction                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_contraction_varqCallbackCallsEveryDoor_everyDoorRefuses() public {
        _prepare();
        _sweepDoors(false);
    }

    /// @dev Any exit size, any door
    function _fuzzContractionDoor(uint256 ftIn, uint256 doorSeed) internal {
        _prepare();
        contractIn = bound(ftIn, 1e18, contractIn);
        Door[] memory ds = _doors(address(caller));
        _tryDoor(false, ds[bound(doorSeed, 0, ds.length - 1)]);
    }

    function test_contraction_ssammSwapInTheCallback_matchesTheSwapAfterIt() public {
        _prepare();
        _checkSwap(false);
    }

    function test_contraction_readsInTheCallback_matchTheReadsAfterIt() public {
        _prepare();
        _checkReads(false, _contractionTransients());
    }

    /// @dev The vpAMM position has left, the books that take its value have not moved yet: `navL` reads low
    function test_contraction_navLInTheCallback_isBelowBeforeAndAfter() public {
        _prepare();
        (uint256 before, uint256 inside, uint256 after_) = _readAround(false, abi.encodeCall(MetaVifi.navL, ()));
        assertLt(inside, before, "below the value from before");
        assertLt(inside, after_, "below the final value");
    }

    /// @dev An integrator redeems more than the headroom and reads the float figures from its callback: the escrow
    /// is booked down and the redemption tokens are not burned yet, so each read refuses by name, not with a figure
    function test_contraction_theFloatReadsRefuseInsideAnExitLargerThanTheHeadroom() public {
        _prepare();
        fundUSDC(address(caller), LARGE_IN);
        caller.expand(id, -int256(LARGE_IN), address(caller));
        contractIn = IERC20(address(metaVifi.currency(id).ft)).balanceOf(address(caller));
        DataTypes.Currency memory before = metaVifi.currency(id);
        uint256 unburned = before.rt.totalSupply() / 1e12;

        bytes[3] memory reads = [
            abi.encodeCall(MetaVifi.navL, ()),
            abi.encodeCall(MetaVifi.maxDraw, ()),
            abi.encodeCall(MetaVifi.deployableFloat, ())
        ];
        for (uint256 i = 0; i < reads.length; i++) {
            uint256 snap = vm.snapshotState();
            caller.arm(address(metaVifi), reads[i]);
            assertGt(_run(false), 0, "the exit itself pays");
            DataTypes.Currency memory settled = metaVifi.currency(id);
            assertLt(settled.sU, unburned, "the exit is larger than the headroom");
            assertTrue(caller.reentered(), "the callback made the read");
            assertFalse(caller.succeeded(), "the read is refused inside the callback");
            assertEq(
                caller.returned(),
                abi.encodeWithSelector(Errors.Core__HeadroomNegative.selector, settled.sU, unburned),
                "with the escrow and the unburned supply"
            );
            _readNow(reads[i]);
            vm.revertToState(snap);
        }
    }
}

/// @notice The suite with the FT as currency0 of the ssAMM
contract ReentrantVarqCallbackFtFirstTest is ReentrantVarqCallbackSuite {
    function _fiatAddress() internal pure override returns (address) {
        return address(type(uint160).max);
    }

    /// Each run opens a currency and runs one door, so every profile caps the run count.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 128
    function test_fuzz_expansion_varqCallbackCallsADoor_aDoorRefuses(uint256 usdcIn, uint256 doorSeed) public {
        _fuzzExpansionDoor(usdcIn, doorSeed);
    }

    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 128
    function test_fuzz_contraction_varqCallbackCallsADoor_aDoorRefuses(uint256 ftIn, uint256 doorSeed) public {
        _fuzzContractionDoor(ftIn, doorSeed);
    }
}

/// @notice The suite with the FT as currency1 of the ssAMM
contract ReentrantVarqCallbackFiatFirstTest is ReentrantVarqCallbackSuite {
    function _fiatAddress() internal pure override returns (address) {
        return address(uint160(0xF1A7));
    }

    /// Each run opens a currency and runs one door, so every profile caps the run count.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 128
    function test_fuzz_expansion_varqCallbackCallsADoor_aDoorRefuses(uint256 usdcIn, uint256 doorSeed) public {
        _fuzzExpansionDoor(usdcIn, doorSeed);
    }

    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 128
    function test_fuzz_contraction_varqCallbackCallsADoor_aDoorRefuses(uint256 ftIn, uint256 doorSeed) public {
        _fuzzContractionDoor(ftIn, doorSeed);
    }
}
