// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {IFullRangeV4Reference} from "test/utils/IFullRangeV4Reference.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice A core with a harness, a factory, a keeper and a lens on the Base fork, and helpers that admit
/// currencies and read a currency's vpAMM: for the suites that drive the vpAMM through the real core
abstract contract VpammCoreFixture is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiLens internal lens;
    ViFiFactory internal factory;
    address internal rateSource;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant GENESIS_HUB = 50_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant ADD = 10_000e6;

    function setUp() public virtual override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        lens = _deployLens(meta);
    }

    /// @dev Puts `amount` USDC into the core's float
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev Admits a currency over its own rate source and its own hooks
    function _create(string memory currencyName, uint256 provision) internal returns (bytes32) {
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor(currencyName),
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(1_000)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    /// @dev Both currency orders of the vpAMM's key, each on its own currency. The order is a property of the
    /// factory's deployment nonce, so currencies are admitted until each order has turned up
    function _bothOrders(uint256 provision) internal returns (bytes32 ftFirst, bytes32 rtFirst) {
        _fillFloat(GENESIS_FLOAT);
        for (uint256 i = 0; i < 16 && (ftFirst == bytes32(0) || rtFirst == bytes32(0)); i++) {
            bytes32 cid = _create(string.concat("P", vm.toString(i)), provision);
            if (meta.currency(cid).ftIsCurrency0) {
                if (ftFirst == bytes32(0)) ftFirst = cid;
            } else if (rtFirst == bytes32(0)) {
                rtFirst = cid;
            }
        }
        assertTrue(ftFirst != bytes32(0) && rtFirst != bytes32(0), "both orders reached");
    }

    /// @dev The standing currency, with its hub topped up as the depth suites do
    function _genesis() internal returns (bytes32 id) {
        _fillFloat(GENESIS_FLOAT);
        id = _create("NGN", PROVISION);
        meta.pushToHub(id, GENESIS_HUB);
    }

    /// @dev A currency whose circulating fiat has all gone back into the core: the Issuer takes its genesis
    /// book out and sells every fiat token back. Nothing is then owed to a seller, so the pool's whole redemption
    /// reserve may be removed
    function _drained() internal returns (bytes32 id) {
        id = _genesis();
        DataTypes.Currency memory c = meta.currency(id);
        _exitGenesisBook(meta, id);
        uint256 held = c.ft.balanceOf(issuer);
        TestSwapper seller = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        vm.prank(issuer);
        c.ft.transfer(address(seller), held);
        seller.contraction(id, held, address(seller));
    }

    /// @dev A v4 full-range reference pool on a local PoolManager, opened at `sqrtPriceX96` and seeded with the
    /// two offers, in the order of the vpAMM key it stands in for
    function _deployReference(uint160 sqrtPriceX96, uint256 offer0, uint256 offer1)
        internal
        returns (IFullRangeV4Reference ref)
    {
        address manager = deployCode("test/utils/FullRangeV4Reference.sol:ReferencePoolManager");
        ref = IFullRangeV4Reference(
            deployCode(
                "test/utils/FullRangeV4Reference.sol:FullRangeV4Reference", abi.encode(manager, uint256(sqrtPriceX96))
            )
        );
        ref.seed(offer0, offer1);
    }

    /// @dev The pool's live reserves, redemption tokens then fiat
    function _legs(bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(id);
        return VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
    }

    /// @dev The pair the pool's price is read from, redemption tokens then fiat
    function _priceLegs(bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = meta.currency(id);
        return VpammReads.priceReserves(c.vpammKey, c.ftIsCurrency0);
    }
}
