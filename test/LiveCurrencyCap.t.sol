// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ForcedTerminationFixture} from "test/ForcedTermination.t.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

/// @notice The registry's cap on live currencies. A terminated currency keeps its entry in the registry for its
/// claims and frees its place, so the cap counts the live entries and not the length of the registry
contract LiveCurrencyCapTest is ForcedTerminationFixture {
    // The cap, restated so that the suite names the figure it pins
    uint256 internal constant LIVE_LIMIT = 8;
    // The refusal, by its signature, so that the expected bytes name the error and its argument
    bytes4 internal constant LIMIT_SELECTOR = bytes4(keccak256("Core__LiveCurrencyLimitReached(uint256)"));
    // The terminated entries of the long registry
    uint256 internal constant TERMINATED_ENTRIES = 12;
    // The float every run needs, in provisions: the most live currencies at one time, with the one a test adds
    uint256 internal constant FLOAT_PROVISIONS = 14;

    address internal guardian = makeAddr("capGuardian");
    address internal curator = makeAddr("capCurator");
    uint256 internal opened;

    function setUp() public override {
        super.setUp();
        uint256 more = FLOAT_PROVISIONS * PROVISION;
        fundUSDC(lp, more);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), more);
        vault.deposit(more, lp);
        vm.stopPrank();
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
    }

    // The admission parameters of the next currency, under a name no earlier one used
    function _next() internal returns (ViFiFactory.CurrencyParams memory) {
        string memory name = string.concat("L", vm.toString(opened++));
        return ViFiFactory.CurrencyParams({
            currencyName: name,
            rwaFiat: Addresses.CNGN,
            rateSource: _gateFor(name),
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: FEE_20_BPS,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(_deployHookFor(SSAMM_A)),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
    }

    function _admitNext() internal returns (bytes32 cid) {
        cid = _admit(_next());
        ids.push(cid);
    }

    // Closes a currency through the Curator's door
    function _close(bytes32 cid) internal {
        vm.prank(guardian);
        meta.cosignTermination(cid);
        vm.prank(curator);
        keeper.declareTermination(cid);
    }

    function _live() internal view returns (uint256 count) {
        for (uint256 i = 0; i < ids.length; i++) {
            if (!meta.currency(ids[i]).terminated) count++;
        }
    }

    // The ninth live currency is refused, with the cap in the error, and the refusal leaves the registry and the
    // float as they were
    function _expectRefusal() internal {
        ViFiFactory.CurrencyParams memory p = _next();
        uint256 entries = meta.currencyCount();
        uint256 floatBefore = meta.aU();
        vm.expectRevert(abi.encodeWithSelector(LIMIT_SELECTOR, LIVE_LIMIT));
        _admit(p);
        assertEq(meta.currencyCount(), entries, "a refusal adds no entry");
        assertEq(meta.aU(), floatBefore, "and draws nothing from the float");
    }

    function test_createCurrency_admitsEightLiveCurrenciesAndRefusesTheNinth() public {
        for (uint256 i = 0; i < LIVE_LIMIT; i++) {
            _admitNext();
        }
        assertEq(meta.currencyCount(), LIVE_LIMIT, "eight entries");
        assertEq(_live(), LIVE_LIMIT, "eight live");
        _expectRefusal();
    }

    function test_createCurrency_admitsAgainOnceACurrencyTerminates() public {
        for (uint256 i = 0; i < LIVE_LIMIT; i++) {
            _admitNext();
        }
        _expectRefusal();

        _close(ids[3]);
        assertEq(_live(), LIVE_LIMIT - 1, "a close frees a place");
        _admitNext();
        assertEq(meta.currencyCount(), LIVE_LIMIT + 1, "the closed entry stays in the registry");
        assertEq(_live(), LIVE_LIMIT, "and the registry is full again");
        _expectRefusal();
    }

    function test_createCurrency_countsLiveEntriesNotTheRegistryLength() public {
        // Twelve currencies that close at once leave twelve terminated entries, then eight live ones fill the cap
        for (uint256 i = 0; i < TERMINATED_ENTRIES; i++) {
            _close(_admitNext());
        }
        assertEq(_live(), 0, "every early entry is closed");
        for (uint256 i = 0; i < LIVE_LIMIT; i++) {
            _admitNext();
        }
        assertEq(meta.currencyCount(), TERMINATED_ENTRIES + LIVE_LIMIT, "twenty entries");
        assertEq(_live(), LIVE_LIMIT, "eight of them live");
        for (uint256 i = 0; i < TERMINATED_ENTRIES; i++) {
            assertTrue(meta.currency(ids[i]).terminated, "the first twelve are terminated");
        }
        _expectRefusal();

        _close(ids[TERMINATED_ENTRIES]);
        _admitNext();
        assertEq(meta.currencyCount(), TERMINATED_ENTRIES + LIVE_LIMIT + 1, "a close frees a place in a long registry");
        assertEq(_live(), LIVE_LIMIT, "and the live count is back at the cap");
    }
}
