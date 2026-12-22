// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {HolderCutFixture} from "test/utils/HolderCutFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MintLib} from "src/lib/MintLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice MintLib's own boundary. Its behaviour inside the core is exercised through expansion and addDepth
/// (Expansion, Depth, Mint and the router suites); this file pins what a caller who bypasses the core meets.
contract MintLibTest is Test {
    /// @dev A direct CALL runs the library in its own context, with no core storage behind the pointers it is
    /// handed. solc's guard on a state-changing library function refuses it before any argument is read, so
    /// the revert carries no data.
    function test_expansion_revertsOnADirectCall() public {
        (bool ok, bytes memory ret) = address(MintLib)
            .call(
                abi.encodeWithSelector(
                    MintLib.expansion.selector,
                    uint256(0),
                    uint256(0),
                    uint256(0),
                    address(0),
                    bytes32(0),
                    int256(1),
                    address(this)
                )
            );
        assertFalse(ok, "a direct expansion call must revert");
        assertEq(ret.length, 0, "the library guard reverts with no data");
    }

    function test_addDepth_revertsOnADirectCall() public {
        (bool ok, bytes memory ret) = address(MintLib)
            .call(abi.encodeWithSelector(MintLib.addDepth.selector, uint256(0), address(0), bytes32(0), uint256(1)));
        assertFalse(ok, "a direct addDepth call must revert");
        assertEq(ret.length, 0, "the library guard reverts with no data");
    }

    /// @dev The library is deployed code, not an inlined copy: the core reaches it by delegatecall
    function test_mintLib_isDeployedCode() public view {
        assertGt(address(MintLib).code.length, 0, "MintLib has code at its link address");
    }
}

/// @notice MintLib's behaviour through the core's own doors on a Base fork, at a live fee: the entry fee, its split
/// between the vault and the Guarantors, and the escrow it leaves, for exact-in and exact-out expansions
contract MintLibBehaviourTest is HolderCutFixture {
    uint256 internal constant MAX_ENTRY = 50_000e6;

    function setUp() public override {
        super.setUp();
        _deposit(lp, LP_SEED);
        id = _createCurrency("NGN");
    }

    function _fee(uint256 usdcIn, uint256 gamma) internal pure returns (uint256) {
        return Math.mulDiv(usdcIn, gamma, 1e18, Math.Rounding.Ceil);
    }

    /// @dev Whatever the entry pays reaches three ledgers and no other: the fee splits between the vault's and the
    /// Guarantors' books by the currency's share, rounded as the core does, and the rest is the escrow
    function _assertBooked(DataTypes.Currency memory before_, uint256 usdcIn) internal view {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 fee = _fee(usdcIn, c.gamma);
        uint256 alphaShare = Math.mulDiv(fee, c.alphaBps, 10_000);
        assertEq(c.qU - before_.qU, alphaShare, "the vault's share of the fee");
        assertEq(c.bU - before_.bU, fee - alphaShare, "the Guarantors' share is the rest of it");
        assertEq(c.sU - before_.sU, usdcIn - fee, "the escrow takes the net");
        assertEq(c.hU, before_.hU, "the hub does not move");
    }

    /// @dev For any entry, the fee is the gross input times gamma rounded up and the escrow takes the net. At least
    /// one raw unit of fee is charged on every nonzero entry
    /// Killed by: rounding the fee down, which charges nothing on an entry under 1 / gamma raw units
    function test_fuzz_expansion_booksTheFeeRoundedUpAndTheNetAsEscrow(uint256 usdcIn) public {
        usdcIn = bound(usdcIn, 1, MAX_ENTRY);
        DataTypes.Currency memory before_ = meta.currency(id);
        assertGt(before_.gamma, 0, "not vacuous: the currency charges a fee");
        fundUSDC(address(router), usdcIn);

        router.expansion(id, usdcIn, user);

        _assertBooked(before_, usdcIn);
        DataTypes.Currency memory c = meta.currency(id);
        assertGe(c.qU + c.bU - before_.qU - before_.bU, 1, "every nonzero entry pays at least one raw unit");
    }

    /// @dev Exact-out: the recipient gets exactly the fiat asked for, the router is charged what it reports, and the
    /// fee is the ceiling of that charge, so the three ledgers take exactly what the router paid
    /// Killed by: booking the fee on the net instead of the gross, which leaves the ledgers one unit short of the
    /// charge
    function test_fuzz_expansionExactOut_booksTheWholeChargeAndDeliversExactly(uint256 want) public {
        want = bound(want, 1e16, 1e24);
        DataTypes.Currency memory before_ = meta.currency(id);
        fundUSDC(address(router), MAX_ENTRY);
        uint256 balanceBefore = usdc.balanceOf(address(router));

        router.expand(id, int256(want), user);

        uint256 charged = balanceBefore - usdc.balanceOf(address(router));
        assertGt(charged, 0, "not vacuous: the entry was charged");
        assertEq(before_.ft.balanceOf(user), want, "the recipient holds exactly the fiat asked for");
        _assertBooked(before_, charged);
    }
}
