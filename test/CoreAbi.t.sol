// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

/// @notice The core's selectors and return sizes that other contracts have built in: the three hooks, the factory,
/// the keeper, the vault and the venue adapters. An upgrade of the core does not change them with it
/// @dev Every selector and size is a literal, taken from `cast sig` of the signature beside it. A selector read off
/// MetaVifi would follow a changed signature and prove nothing. Each call goes to a live core through its proxy: a
/// gated function must answer with its own refusal, which a missing selector cannot (the core has no fallback, so an
/// unknown selector reverts with no data)
contract CoreAbiTest is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant WORD = 32;
    // The registry entry: three addresses, three pool keys of five words each and twenty more words.
    uint256 internal constant CURRENCY_WORDS = 38;
    uint256 internal constant SSAMM_HOOKS_WORD = 13;
    uint256 internal constant RWA_FIAT_WORD = 14;
    uint256 internal constant ISSUER_WORD = 15;
    // id, the registry entry, the six genesis amounts and the theta floor.
    uint256 internal constant REGISTER_WORDS = 1 + CURRENCY_WORDS + 6 + 1;

    MetaVifi internal meta;
    ViFiFactory internal factory_;
    bytes32 internal id;
    address internal ssammHook_;
    address internal stranger = makeAddr("stranger");

    function setUp() public override {
        super.setUp();
        meta = _deployGovernedCore(RR_MAX);
        meta.setVault(lp);
        factory_ = _deployFactory(meta);
        meta.setFactory(address(factory_));
        _deployKeeper(meta, factory_);
        fundUSDC(lp, 2 * PROVISION);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), 2 * PROVISION);
        meta.putFloat(2 * PROVISION);
        vm.stopPrank();
        ssammHook_ = address(_deployHookFor(1_000));
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: _gateFor("NGN"),
                issuer: issuer,
                provision: PROVISION,
                premium: 66650670505745287797,
                buffer: 0.5e18,
                gamma: 0.002e18,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: 1_000,
                ssammFee: 0,
                ssammHook: ssammHook_,
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
    }

    function test_coreAbi_theDependantsKeepTheirSelectors() public {
        _checkHooks();
        _checkFactory();
        _checkKeeper();
        _checkVault();
        _checkAdapters();
        _checkUpgradeAuthority();
    }

    /// @dev VARQHook, ssAMMHook and vpAMMHook
    function _checkHooks() internal {
        _read(0xc45a0155, "", WORD); // factory()
        _read(0xaced1661, "", WORD); // keeper()
        _read(0x0a445a90, abi.encode(id), WORD); // rentIndex(bytes32)
        _read(0xda748b10, "", WORD); // pausedUntil()
        _read(0xa00ba585, abi.encode(id), WORD); // pausedUntilOf(bytes32)

        bytes memory swapArgs = abi.encode(id, int256(-1e6), stranger, bytes(""));
        bytes memory notInLock = abi.encodeWithSelector(bytes4(keccak256("Core__NotInLock()")));
        _refused(0xa4eae124, swapArgs, notInLock); // expansion(bytes32,int256,address,bytes)
        _refused(0xc93ad546, swapArgs, notInLock); // contraction(bytes32,int256,address,bytes)
        // syncTheta(bytes32)
        _refused(
            0x879a06c9,
            abi.encode(id),
            abi.encodeWithSelector(
                bytes4(keccak256("Core__NotAuthorized(address,bytes4)")), stranger, bytes4(0x879a06c9)
            )
        );
    }

    function _checkFactory() internal {
        assertEq(_addressAt(_read(0x3e413bee, "", WORD), 0), Addresses.USDC, "usdc()");
        assertEq(_addressAt(_read(0xdc4c90d3, "", WORD), 0), Addresses.POOL_MANAGER, "poolManager()");
        assertEq(_addressAt(_read(0xaced1661, "", WORD), 0), address(keeper), "keeper()");

        // currency(bytes32), with the words the factory and the keeper read out of it
        bytes memory entry = _read(0x9021fd1e, abi.encode(id), CURRENCY_WORDS * WORD);
        assertEq(_addressAt(entry, SSAMM_HOOKS_WORD), ssammHook_, "ssammKey.hooks");
        assertEq(_addressAt(entry, RWA_FIAT_WORD), Addresses.CNGN, "rwaFiat");
        assertEq(_addressAt(entry, ISSUER_WORD), issuer, "issuer");

        // registerCurrency(bytes32,(...),(uint256,uint256,uint256,uint256,uint256,uint256),uint256)
        _refused(
            0xfbc548ca,
            new bytes(REGISTER_WORDS * WORD),
            abi.encodeWithSelector(bytes4(keccak256("Core__NotFactory()")))
        );
    }

    function _checkKeeper() internal {
        _read(0x0f0bfc1f, "", WORD); // navL()

        bytes memory notKeeper = abi.encodeWithSelector(bytes4(keccak256("Core__NotKeeper()")));
        // addLiquidity(bytes32,address,uint256,uint256,uint256)
        _refused(0x302a1690, abi.encode(id, stranger, 1, 1, 1), notKeeper);
        // requestRemoveLiquidity(bytes32,address,uint256)
        _refused(0xab4691b9, abi.encode(id, stranger, 1), notKeeper);
        // removeLiquidity(bytes32,address,uint256,uint256)
        _refused(0xae3edfe9, abi.encode(id, stranger, 0, 0), notKeeper);
        _refused(0x6bdb838c, abi.encode(id, stranger), notKeeper); // claimBook(bytes32,address)
        _refused(0xf7e02f71, abi.encode(id), notKeeper); // sweepssAMM(bytes32)
        _refused(0x7250e84d, abi.encode(id, 1), notKeeper); // addDepth(bytes32,uint256)
        _refused(0x4ada7f78, abi.encode(id, 1), notKeeper); // removeDepth(bytes32,uint256)
        _refused(0xb05fa46e, "", notKeeper); // realizeForLoss()
        _refused(0xf599cf62, "", notKeeper); // markYield()
        _refused(0x45289788, abi.encode(stranger, 1, bytes32(0)), notKeeper); // writeDown(address,uint256,bytes32)
        _refused(0x30a57b33, abi.encode(id), notKeeper); // declareTermination(bytes32)
        _refused(0xb50ec62c, abi.encode(id), notKeeper); // enforceTermination(bytes32)
    }

    function _checkVault() internal {
        bytes memory notVault = abi.encodeWithSelector(bytes4(keccak256("Core__NotVault()")));
        _refused(0x44f92d66, abi.encode(1), notVault); // putFloat(uint256)
        _refused(0x2e0298ca, abi.encode(1), notVault); // drawFloat(uint256)
        _refused(0x820bc2be, abi.encode(1), notVault); // reserveFloat(uint256)
        _refused(0x79259b17, abi.encode(1), notVault); // releaseFloat(uint256)
        _refused(0x51f6f01d, abi.encode(1), notVault); // accrueManagerFee(uint256)

        _read(0xc1590cd7, "", WORD); // nav()
        _read(0xc802cac7, "", 3 * WORD); // vaultLiquidity()
        _read(0xa3ec388c, "", WORD); // terminationPending()
        _read(0x0f6af0e8, "", 4 * WORD); // aycStatus(), with no venue unreadable
        _read(0xf79001c5, "", WORD); // adapterCount()
        _read(0x57fead74, abi.encode(stranger), 7 * WORD); // admissionParams(address)
        _read(0x55afc74c, abi.encode(stranger), WORD); // aycMarked(address)
        _read(0xe3512bed, "", WORD); // pendingGain()
        _read(0xeb26615c, "", WORD); // depthNavCapBps()
        // adapters(uint256), past the end of an empty list
        _refused(0x4ef501ac, abi.encode(0), abi.encodeWithSelector(bytes4(keccak256("Panic(uint256)")), uint256(0x32)));
    }

    function _checkAdapters() internal view {
        _read(0xcbe70a4a, abi.encode(stranger), WORD); // gainCeilingBps(address)
    }

    /// @dev The upgrade authority of the contracts around the core. A core without it would stop their upgrades
    function _checkUpgradeAuthority() internal view {
        assertEq(_addressAt(_read(0xaf269745, "", WORD), 0), address(this), "upgrader()");
    }

    /// @dev A view answers with exactly length bytes
    function _read(bytes4 selector, bytes memory args, uint256 length) internal view returns (bytes memory data) {
        bool ok;
        (ok, data) = address(meta).staticcall(abi.encodePacked(selector, args));
        assertTrue(ok, vm.toString(abi.encodePacked(selector)));
        assertEq(data.length, length, vm.toString(abi.encodePacked(selector)));
    }

    /// @dev A stranger's call answers with exactly this revert
    function _refused(bytes4 selector, bytes memory args, bytes memory reason) internal {
        vm.prank(stranger);
        (bool ok, bytes memory data) = address(meta).call(abi.encodePacked(selector, args));
        assertFalse(ok, vm.toString(abi.encodePacked(selector)));
        assertEq(data, reason, vm.toString(abi.encodePacked(selector)));
    }

    function _addressAt(bytes memory data, uint256 word) internal pure returns (address value) {
        uint256 raw;
        assembly ("memory-safe") {
            raw := mload(add(data, mul(add(word, 1), 32)))
        }
        value = address(uint160(raw));
    }
}
