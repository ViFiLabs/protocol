// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {VpammCoreFixture} from "test/utils/VpammCoreFixture.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {vpAMMMath} from "src/math/vpAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Test-only third party that turns tokens it holds into ERC-6909 claims owned by another address, as a
/// donor to the vpAMM hook would
contract ClaimDonor is IUnlockCallback {
    IPoolManager internal immutable poolManager;

    constructor(IPoolManager _poolManager) {
        poolManager = _poolManager;
    }

    function donate(address token, address to, uint256 amount) external {
        poolManager.unlock(abi.encode(token, to, amount));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "ClaimDonor: not the PoolManager");
        (address token, address to, uint256 amount) = abi.decode(data, (address, address, uint256));
        poolManager.sync(_currency(token));
        IERC20(token).transfer(address(poolManager), amount);
        poolManager.settle();
        poolManager.mint(to, uint256(uint160(token)), amount);
        return "";
    }

    function _currency(address token) private pure returns (Currency) {
        return Currency.wrap(token);
    }
}

/// @notice The vpAMM through the real core on the Base fork: the core's swaps are priced by the maths on the
/// hook's ledger, in both token orders, and the ledger stays isolated per currency and ignores what a donor
/// sends the hook
contract vpAMMCoreTest is VpammCoreFixture {
    /// @dev Both currency orders of the vpAMM's key, each on its own currency. The order is a property of the
    /// factory's deployment nonce, so currencies are admitted until each order has turned up
    function _bothOrders() internal returns (bytes32 ftFirst, bytes32 rtFirst) {
        _fillFloat(GENESIS_FLOAT);
        for (uint256 i = 0; i < 16 && (ftFirst == bytes32(0) || rtFirst == bytes32(0)); i++) {
            bytes32 cid = _create(string.concat("P", vm.toString(i)), 1_000e6);
            if (meta.currency(cid).ftIsCurrency0) {
                if (ftFirst == bytes32(0)) ftFirst = cid;
            } else if (rtFirst == bytes32(0)) {
                rtFirst = cid;
            }
        }
        assertTrue(ftFirst != bytes32(0) && rtFirst != bytes32(0), "both orders reached");
    }

    function _claims(bytes32 id, address token) internal view returns (uint256) {
        address hook = address(meta.currency(id).vpammKey.hooks);
        return IPoolManager(Addresses.POOL_MANAGER).balanceOf(hook, uint256(uint160(token)));
    }

    /// @dev What the hook holds for the pool is enough to pay its ledger, and the core's own record of its
    /// redemption tokens in the pool is the ledger's
    function _assertBooks(bytes32 id) internal view {
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 xR, uint256 yF) = _legs(id);
        assertEq(c.xR, xR, "the core's record is the hook's redemption reserve");
        assertGe(_claims(id, address(c.rt)), xR, "claims cover the redemption reserve");
        assertGe(_claims(id, address(c.ft)), yF, "claims cover the fiat reserve");
    }

    /// @dev What one swap did to a pool's ledger, checked against the maths on the ledger before it
    function _assertOneSwap(bytes32 id, uint256 xR, uint256 yF, string memory what) internal view {
        (uint256 xR2, uint256 yF2) = _legs(id);
        if (xR2 > xR) {
            assertEq(yF - yF2, vpAMMMath.amountOut(xR, yF, xR2 - xR), string.concat(what, ": fiat out"));
        } else {
            assertGt(xR, xR2, string.concat(what, ": the pool moved"));
            assertEq(yF2 - yF, vpAMMMath.amountIn(yF, xR, xR - xR2), string.concat(what, ": fiat in"));
        }
        assertGe(xR2 * yF2, xR * yF, string.concat(what, ": the product of the reserves does not fall"));
        _assertBooks(id);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The core's swaps, both orders               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An expansion sends the redemption tokens it minted into the pool, exact-in, and a contraction takes
    /// them back out, exact-out; each is one swap priced on the ledger before it
    function _expandThenContract(bytes32 id) internal {
        TestSwapper swapper = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(swapper), 100e6);
        (uint256 xR, uint256 yF) = _legs(id);
        uint256 ft = swapper.expansion(id, 100e6, address(swapper));
        assertGt(ft, 0, "the expansion paid out");
        _assertOneSwap(id, xR, yF, "expansion");

        (xR, yF) = _legs(id);
        assertGt(swapper.contraction(id, ft / 2, address(swapper)), 0, "the contraction paid out");
        _assertOneSwap(id, xR, yF, "contraction");
    }

    /// @notice Fiat first in the pool's key: redemption tokens in on an expansion, out on a contraction
    function test_core_swapsOnTheCurveWithFiatFirst() public {
        (bytes32 ftFirst,) = _bothOrders();
        assertTrue(meta.currency(ftFirst).ftIsCurrency0, "the order under test");
        _expandThenContract(ftFirst);
    }

    /// @notice Redemption tokens first in the pool's key
    function test_core_swapsOnTheCurveWithRedemptionTokensFirst() public {
        (, bytes32 rtFirst) = _bothOrders();
        assertFalse(meta.currency(rtFirst).ftIsCurrency0, "the order under test");
        _expandThenContract(rtFirst);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Isolation                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Two currencies share one hook, and a swap on one leaves the other's ledger, claims and price alone
    function test_core_twoCurrenciesOnOneHookStayIsolated() public {
        (bytes32 a, bytes32 b) = _bothOrders();
        assertEq(
            address(meta.currency(a).vpammKey.hooks), address(meta.currency(b).vpammKey.hooks), "one hook serves both"
        );
        (uint256 xB, uint256 yB) = _legs(b);
        uint256 claimsRt = _claims(b, address(meta.currency(b).rt));
        uint256 claimsFt = _claims(b, address(meta.currency(b).ft));
        uint256 rhoB = lens.rho(b);

        _expandThenContract(a);

        (uint256 xB2, uint256 yB2) = _legs(b);
        assertEq(xB2, xB, "the other pool's redemption reserve did not move");
        assertEq(yB2, yB, "nor its fiat reserve");
        assertEq(_claims(b, address(meta.currency(b).rt)), claimsRt, "nor its claims on the redemption token");
        assertEq(_claims(b, address(meta.currency(b).ft)), claimsFt, "nor its claims on the fiat token");
        assertEq(lens.rho(b), rhoB, "nor its price");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Claims sent to the hook                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Fiat claims sent to the hook raise its claim balance and nothing the core reads: not the ledger,
    /// not the price, not navL
    function test_core_claimsDonatedToTheHookMoveNoReader() public {
        bytes32 id = _genesis();
        DataTypes.Currency memory c = meta.currency(id);
        ClaimDonor donor = new ClaimDonor(IPoolManager(Addresses.POOL_MANAGER));
        TestSwapper swapper = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        fundUSDC(address(swapper), 100e6);
        uint256 donated = swapper.expansion(id, 100e6, address(donor));
        assertGt(donated, 0, "the donor holds fiat tokens");

        (uint256 xR, uint256 yF) = _legs(id);
        (uint256 px, uint256 py) = _priceLegs(id);
        uint256 rho = lens.rho(id);
        uint256 navL = meta.navL();
        uint256 claims = _claims(id, address(c.ft));

        donor.donate(address(c.ft), address(c.vpammKey.hooks), donated);

        assertEq(_claims(id, address(c.ft)), claims + donated, "the hook's claims rose");
        (uint256 xR2, uint256 yF2) = _legs(id);
        assertEq(xR2, xR, "the redemption reserve did not move");
        assertEq(yF2, yF, "nor the fiat reserve");
        (uint256 px2, uint256 py2) = _priceLegs(id);
        assertEq(px2, px, "nor the price pair");
        assertEq(py2, py, "on either leg");
        assertEq(lens.rho(id), rho, "nor rho");
        assertEq(meta.navL(), navL, "nor navL");

        // The donated claims stay stranded: a swap and a deposit still run on the ledger.
        keeper.addDepth(id, ADD, 1, type(uint160).max);
        _expandThenContract(id);
    }
}
