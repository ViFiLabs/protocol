// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BeaconProxy} from "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {PlainLogic} from "test/utils/UpgradeMocks.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";
import {Errors} from "src/utils/Errors.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";

/// @notice The selectors and return sizes of the contracts around the core that another contract has built in: the
/// three hooks, the keeper, the factory, the oracle gate and its zk verifier, and of the hook beacon
/// @dev The callers are the core and its libraries, the vault, the PoolManager, the factory, the keeper, and the gate
/// and zk verifier between themselves. Every selector is a literal, taken from `cast sig` of the signature beside it,
/// and every size is counted in words. A selector read off the contract would follow a changed signature and prove
/// nothing. Each call goes to a live deployment: a gated function must answer with its own refusal, which a missing
/// selector cannot (none of these contracts has a fallback, so an unknown selector reverts with no data)
contract PeripheryAbiTest is ForkFixture, IUnlockCallback {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant WORD = 32;
    // A PoolKey: two currencies, the fee, the tick spacing and the hook.
    uint256 internal constant KEY_WORDS = 5;
    // A poke answers whether the print was accepted, the new rate and the reject reason.
    uint256 internal constant POKE_WORDS = 3;
    bytes4 internal constant NOT_POOL_MANAGER = bytes4(keccak256("NotPoolManager()"));

    MetaVifi internal meta;
    ViFiFactory internal factory_;
    bytes32 internal id;
    ViFiFactory.CurrencyParams internal params;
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
        address ssammHook_ = address(_deployHookFor(1_000));
        params = ViFiFactory.CurrencyParams({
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
        });
        id = _admit(params);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        The ssAMM hook                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Called by the core's libraries, the factory and the keeper
    function test_peripheryAbi_ssAMMHookKeepsItsViews() public view {
        address hook = _ssamm();
        _read(hook, 0x182148ef, "", KEY_WORDS * WORD); // poolKey()
        _read(hook, 0x3a98ef39, "", WORD); // totalShares()
        _read(hook, 0xce7c2ac2, abi.encode(issuer), WORD); // shares(address)
        _read(hook, 0x2d9d5336, abi.encode(issuer), WORD); // pendingShares(address)
        _read(hook, 0x47cd4fbe, "", WORD); // invariantD()
        _read(hook, 0x685150b8, "", 2 * WORD); // wadScales()
        _read(hook, 0x9d0ee77b, abi.encode(Addresses.CNGN), WORD); // wadScale(address)
        _read(hook, 0x455611f2, "", WORD); // amplification()
        _read(hook, 0x56ca5851, "", WORD); // commitmentLock()
        _read(hook, 0x1feeece2, "", WORD); // currencyId()
        assertEq(_addressAt(_read(hook, 0xd003d695, "", WORD), 0), address(meta), "metaVifi()");
        // upgradeId(), which the beacon reads of a logic it is given
        _read(hook, 0xa233aa9c, "", 3 * WORD);
    }

    /// @dev Called by the core, except claimEscrow, which the keeper calls, and bindCurrency, which the factory calls
    function test_peripheryAbi_ssAMMHookKeepsItsGatedCalls() public {
        address hook = _ssamm();
        bytes memory notCore = abi.encodeWithSelector(Errors.ssAMM__NotMetaVifi.selector);
        BaseCustomAccounting.AddLiquidityParams memory add;
        BaseCustomAccounting.RemoveLiquidityParams memory remove;
        remove.deadline = type(uint256).max;

        _refused(hook, 0xc2c18a57, abi.encode(issuer), notCore); // settleRent(address)
        // addLiquidity((uint256,uint256,uint256,uint256,uint256,int24,int24,bytes32))
        _refused(hook, 0x5cfd018a, abi.encode(add), notCore);
        _refused(hook, 0x01780cc6, abi.encode(issuer, 1), notCore); // requestRemoveLiquidity(address,uint256)
        // removeLiquidity((uint256,uint256,uint256,uint256,int24,int24,bytes32))
        _refused(hook, 0xe43aa502, abi.encode(remove), notCore);
        _refused(hook, 0x492e4fd8, abi.encode(issuer), notCore); // claimBook(address)
        _refused(hook, 0xb8dc491b, abi.encode(address(meta), issuer), notCore); // sweep(address,address)
        // claimEscrow(address)
        _refused(hook, 0xf9b0631e, abi.encode(issuer), abi.encodeWithSelector(Errors.ssAMM__NotKeeper.selector));
        // bindCurrency(bytes32)
        _refused(hook, 0x6c0e1c91, abi.encode(id), abi.encodeWithSelector(Errors.ssAMM__NotFactory.selector));
        // initialize(bytes), the call every beacon proxy's constructor makes and nobody can make again
        _refused(
            hook,
            0x439fab91,
            abi.encode(abi.encode(uint256(1_000), uint256(SSAMM_TAU))),
            abi.encodeWithSelector(Initializable.InvalidInitialization.selector)
        );
    }

    /// @dev The sizes the core's libraries and the keeper decode from calls that move state, read as the caller. The
    /// payouts run with no lock open, so the hook holds each leg in escrow. addLiquidity, claimEscrow and sweep need
    /// an open lock
    function test_peripheryAbi_ssAMMHookKeepsItsReturnSizes() public {
        address hook = _ssamm();
        BaseCustomAccounting.AddLiquidityParams memory add = _fundedDeposit(hook);
        // addLiquidity((uint256,uint256,uint256,uint256,uint256,int24,int24,bytes32))
        _calledInLock(hook, address(meta), 0x5cfd018a, abi.encode(add), WORD);
        _called(hook, address(meta), 0xc2c18a57, abi.encode(issuer), WORD); // settleRent(address)
        _called(hook, address(meta), 0x01780cc6, abi.encode(issuer, 1), WORD); // requestRemoveLiquidity(address,uint256)

        vm.warp(block.timestamp + ssAMMHook(hook).commitmentLock());
        BaseCustomAccounting.RemoveLiquidityParams memory remove;
        remove.deadline = block.timestamp;
        remove.userInputSalt = bytes32(uint256(uint160(issuer)));
        // removeLiquidity((uint256,uint256,uint256,uint256,int24,int24,bytes32))
        _called(hook, address(meta), 0xe43aa502, abi.encode(remove), WORD);
        _called(hook, address(meta), 0x492e4fd8, abi.encode(issuer), 2 * WORD); // claimBook(address)

        _calledInLock(hook, address(keeper), 0xf9b0631e, abi.encode(issuer), 2 * WORD); // claimEscrow(address)
        // sweep(address,address)
        _calledInLock(hook, address(meta), 0xb8dc491b, abi.encode(address(meta), issuer), 2 * WORD);
    }

    /// @dev Makes the call _calledInLock asks for, with the PoolManager unlocked
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (address target, address caller, bytes4 selector, bytes memory args, uint256 length) =
            abi.decode(data, (address, address, bytes4, bytes, uint256));
        return _called(target, caller, selector, args, length);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The VARQ and vpAMM hooks                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev poolKey and varqCallback are the core's, the rest the factory's
    function test_peripheryAbi_VARQHookKeepsItsSelectors() public {
        address hook = address(meta.currency(id).varqKey.hooks);
        _read(hook, 0x182148ef, "", KEY_WORDS * WORD); // poolKey()
        assertEq(_addressAt(_read(hook, 0xd003d695, "", WORD), 0), address(meta), "metaVifi()");
        assertEq(_addressAt(_read(hook, 0x3e413bee, "", WORD), 0), Addresses.USDC, "usdc()");
        // bind(bytes32)
        _refused(hook, 0x709152a1, abi.encode(id), abi.encodeWithSelector(Errors.VARQ__NotFactory.selector));
        // varqCallback(bytes32,address,uint256,bytes)
        _refused(
            hook,
            0x4d65c71c,
            abi.encode(id, Addresses.USDC, 1, bytes("")),
            abi.encodeWithSelector(Errors.VARQ__NotMetaVifi.selector)
        );
    }

    /// @dev Called by the core's libraries, the factory and the keeper
    function test_peripheryAbi_vpAMMHookKeepsItsSelectors() public {
        address hook = address(vpammDoor);
        PoolKey memory key = meta.currency(id).vpammKey;
        PoolId poolId = PoolIdLibrary.toId(key);
        _read(hook, 0x00bbf1e4, abi.encode(poolId), 2 * WORD); // reserves(bytes32)
        _read(hook, 0x9d97e062, abi.encode(poolId), 2 * WORD); // priceReserves(bytes32)
        assertEq(_addressAt(_read(hook, 0xd003d695, "", WORD), 0), address(meta), "metaVifi()");
        // upgradeId(), which the beacon reads of a logic it is given
        _read(hook, 0xa233aa9c, "", 3 * WORD);
        // initialize(bytes), the call the beacon proxy's constructor made and nobody can make again
        _refused(
            hook,
            0x439fab91,
            abi.encode(bytes("")),
            abi.encodeWithSelector(Initializable.InvalidInitialization.selector)
        );

        bytes memory notCore =
            abi.encodeWithSelector(Errors.vpAMM__UnauthorizedvpAMMLiquidity.selector, address(stranger));
        // deposit((address,address,uint24,int24,address),uint256,uint256)
        _refused(hook, 0xd6d170cf, abi.encode(key, 1, 1), notCore);
        // withdraw((address,address,uint24,int24,address),uint256,uint256)
        _refused(hook, 0xac3267ff, abi.encode(key, 1, 1), notCore);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The PoolManager's calls                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The callbacks each hook's address flags turn on, and the keeper's unlockCallback
    function test_peripheryAbi_thePoolManagerKeepsItsCallbacks() public {
        DataTypes.Currency memory c = meta.currency(id);
        _checkCallbacks(address(c.ssammKey.hooks), c.ssammKey);
        _checkCallbacks(address(c.varqKey.hooks), c.varqKey);
        _checkCallbacks(address(vpammDoor), c.vpammKey);

        // beforeRemoveLiquidity(address,(address,address,uint24,int24,address),(int24,int24,int256,bytes32),bytes)
        _refused(
            address(c.ssammKey.hooks), 0x21d0ee70, _liquidityArgs(c.ssammKey), abi.encodeWithSelector(NOT_POOL_MANAGER)
        );
        // beforeDonate(address,(address,address,uint24,int24,address),uint256,uint256,bytes)
        _refused(
            address(vpammDoor),
            0xb6a8b0fa,
            abi.encode(stranger, c.vpammKey, 1, 1, bytes("")),
            abi.encodeWithSelector(NOT_POOL_MANAGER)
        );
        // unlockCallback(bytes)
        _refused(
            address(keeper),
            0x91dd7346,
            abi.encode(bytes("")),
            abi.encodeWithSelector(Errors.Keeper__NotPoolManager.selector)
        );
    }

    /// @dev beforeInitialize answers with its own selector, on a hook no pool names yet
    function test_peripheryAbi_hooksAnswerBeforeInitializeInOneWord() public {
        DataTypes.Currency memory c = meta.currency(id);
        ssAMMHook freshssAMM = _deployHookFor(1_000);
        VARQHook freshVARQ = _deployVARQHookFor();

        _checkBeforeInitialize(address(freshssAMM), c.ssammKey);
        _checkBeforeInitialize(address(freshVARQ), c.varqKey);
        _checkBeforeInitialize(address(vpammDoor), c.vpammKey);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The keeper and the factory                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The vault marks the venues through the keeper before it prices
    function test_peripheryAbi_theVaultKeepsItsKeeperCall() public {
        _called(address(keeper), stranger, 0xf599cf62, "", WORD); // markYield()
    }

    /// @dev vpammHook is the core's call, createCurrency and seedAmounts the keeper's
    function test_peripheryAbi_factoryKeepsItsSelectors() public {
        address factory = address(factory_);
        assertEq(_addressAt(_read(factory, 0x9ae079fb, "", WORD), 0), address(vpammDoor), "vpammHook()");
        _read(factory, 0x6059cc08, abi.encode(id), 2 * WORD); // seedAmounts(bytes32)
        // ssammBeacon() and varqBeacon(), which the deploy scripts read
        assertEq(_addressAt(_read(factory, 0x402a36de, "", WORD), 0), address(ssammBeacons[address(meta)]));
        assertEq(_addressAt(_read(factory, 0x92e2cb43, "", WORD), 0), address(varqBeacons[address(meta)]));
        // createCurrency((string,address,address,address,uint256,uint256,uint256,uint256,uint256,uint256,uint256,
        // uint256,address,address,uint24,int24))
        _refused(factory, 0xec7c4655, abi.encode(params), abi.encodeWithSelector(Errors.Factory__NotKeeper.selector));
    }

    /// @dev The keeper decodes the new currency's id
    function test_peripheryAbi_factoryAnswersCreateCurrencyInOneWord() public {
        ViFiFactory.CurrencyParams memory next = params;
        next.currencyName = "ARS";
        next.rateSource = _gateFor("ARS");
        next.ssammHook = address(_deployHookFor(1_000));
        next.varqHook = address(_deployVARQHookFor());
        // createCurrency((string,address,address,address,uint256,uint256,uint256,uint256,uint256,uint256,uint256,
        // uint256,address,address,uint24,int24))
        bytes memory data = _calledInLock(address(factory_), address(keeper), 0xec7c4655, abi.encode(next), WORD);
        assertEq(data, abi.encode(keccak256("ARS")), "createCurrency");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   The oracle gate and verifier              */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev rate, isStale and isPending are read by the core, rate by the keeper, rate, isStale and isBound by the
    /// factory, and lastAcceptedPublishedAt and poke by the zk verifier
    function test_peripheryAbi_oracleGateKeepsItsSelectors() public {
        address gate = address(oracleGate);
        _read(gate, 0xee207024, abi.encode(id), WORD); // rate(bytes32)
        _read(gate, 0xe35804f2, abi.encode(id), WORD); // isStale(bytes32)
        _read(gate, 0xe531d8c7, abi.encode(id), WORD); // isPending(bytes32)
        _read(gate, 0xe0d16cd8, abi.encode(id), WORD); // isBound(bytes32)
        _read(gate, 0xf5118095, abi.encode(id), WORD); // lastAcceptedPublishedAt(bytes32)
        _called(gate, stranger, 0x1504460f, abi.encode(id), POKE_WORDS * WORD); // poke(bytes32)
    }

    /// @dev Called by the gate that created the verifier
    function test_peripheryAbi_oracleZkKeepsItsSelectors() public {
        address zk = oracleGate.zk();
        _read(zk, 0xbbcca700, abi.encode(id), 2 * WORD); // latestPrint(bytes32)
        // proofRequests(bytes32), with the placeholder request the fixture binds
        (bool ok, bytes memory data) = zk.staticcall(abi.encodePacked(bytes4(0xc34cf5c7), abi.encode(id)));
        assertTrue(ok, "proofRequests(bytes32)");
        assertEq(data, abi.encode(address(this), "https://test.example/", keccak256("fixture")), "proofRequests");

        DataTypes.RateProofRequestParams memory request;
        // registerProofRequest(bytes32,(address,uint8,uint64,string,bytes32))
        _refused(
            zk,
            0x774bf9da,
            abi.encode(id, request),
            abi.encodeWithSelector(Errors.OracleZk__OnlyGate.selector, stranger)
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The hook beacon                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The beacon reads this from every new logic, and the beacon cannot be upgraded
    function test_peripheryAbi_upgradeIdKeepsItsShape() public {
        address logic = address(new PlainLogic(address(meta), DataTypes.UpgradeKind.OracleGate));
        bytes memory data = _read(logic, 0xa233aa9c, "", 3 * WORD); // upgradeId()
        assertEq(data, abi.encode(uint256(4), address(meta), logic), "upgradeId()");
    }

    /// @dev A beacon and a logic contract each keep the ordinal they were built with
    function test_peripheryAbi_upgradeKindsKeepTheirOrdinals() public pure {
        assertEq(uint256(DataTypes.UpgradeKind.Unset), 0, "Unset");
        assertEq(uint256(DataTypes.UpgradeKind.ssAMMHook), 1, "ssAMMHook");
        assertEq(uint256(DataTypes.UpgradeKind.VARQHook), 2, "VARQHook");
        assertEq(uint256(DataTypes.UpgradeKind.vpAMMHook), 3, "vpAMMHook");
        assertEq(uint256(DataTypes.UpgradeKind.OracleGate), 4, "OracleGate");
        assertEq(uint256(DataTypes.UpgradeKind.OracleZk), 5, "OracleZk");
        assertEq(uint256(DataTypes.UpgradeKind.Vault), 6, "Vault");
    }

    /// @dev The core calls the two reads before a depth move, and the role table and a scheduled call name the two
    /// setters, so a new vault logic keeps all four
    function test_peripheryAbi_vaultKeepsItsSelectors() public pure {
        assertEq(IVifiUSDC.fees.selector, bytes4(keccak256("fees()")), "fees()");
        assertEq(
            IVifiUSDC.eligibleUnstruckEpoch.selector,
            bytes4(keccak256("eligibleUnstruckEpoch()")),
            "eligibleUnstruckEpoch()"
        );
        assertEq(IVifiUSDC.setFees.selector, bytes4(keccak256("setFees(uint16,uint16,uint16,uint16)")), "setFees");
        assertEq(IVifiUSDC.setEpochTiming.selector, bytes4(keccak256("setEpochTiming(uint64,uint64)")), "timing");
    }

    /// @dev A beacon proxy and the factory read implementation, and the factory and the scripts read isProxy. The
    /// call a new proxy is created with is initialize(bytes), for every logic there will be
    function test_peripheryAbi_hookBeaconKeepsItsSelectors() public {
        // MockHookLogic's permissions: beforeInitialize and beforeAddLiquidity
        uint160 flags = 0x2800;
        address logic = address(uint160(0x4444 << 14) | flags);
        deployCodeTo(
            "test/utils/BeaconHookMocks.sol:MockHookLogic", abi.encode(meta, DataTypes.UpgradeKind.ssAMMHook), logic
        );
        address beacon = address(new HookBeacon(address(meta), DataTypes.UpgradeKind.ssAMMHook, flags, logic));

        assertEq(_addressAt(_read(beacon, 0x5c60da1b, "", WORD), 0), logic, "implementation()");
        _read(beacon, 0x29710388, abi.encode(stranger), WORD); // isProxy(address)

        bytes memory config = abi.encode(uint256(7));
        bytes memory data = abi.encodeWithSelector(0x439fab91, config); // initialize(bytes)
        bytes32 expected = keccak256(abi.encodePacked(type(BeaconProxy).creationCode, abi.encode(beacon, data)));
        bytes32 salt;
        address predicted = vm.computeCreate2Address(salt, expected, beacon);
        while (uint160(predicted) & Hooks.ALL_HOOK_MASK != flags) {
            salt = bytes32(uint256(salt) + 1);
            predicted = vm.computeCreate2Address(salt, expected, beacon);
        }
        assertEq(HookBeacon(beacon).deploy(salt, config), predicted, "initialize(bytes)");
    }

    /// @dev A deposit for the Issuer, with the core holding both legs and approving the hook as it does
    function _fundedDeposit(address hook) internal returns (BaseCustomAccounting.AddLiquidityParams memory add) {
        DataTypes.Currency memory c = meta.currency(id);
        deal(address(c.ft), address(meta), 1e18);
        deal(c.rwaFiat, address(meta), 1e18);
        vm.startPrank(address(meta));
        IERC20(address(c.ft)).approve(hook, 1e18);
        IERC20(c.rwaFiat).approve(hook, 1e18);
        vm.stopPrank();
        add.amount0Desired = 1e18;
        add.amount1Desired = 1e18;
        add.deadline = block.timestamp;
        add.userInputSalt = bytes32(uint256(uint160(issuer)));
    }

    /// @dev The ssAMM hook of the admitted currency
    function _ssamm() internal view returns (address) {
        return address(meta.currency(id).ssammKey.hooks);
    }

    /// @dev The three callbacks every hook has, each refused to anyone but the PoolManager
    function _checkCallbacks(address hook, PoolKey memory key) internal {
        bytes memory refusal = abi.encodeWithSelector(NOT_POOL_MANAGER);
        // beforeInitialize(address,(address,address,uint24,int24,address),uint160)
        _refused(hook, 0xdc98354e, abi.encode(stranger, key, uint160(1 << 96)), refusal);
        // beforeAddLiquidity(address,(address,address,uint24,int24,address),(int24,int24,int256,bytes32),bytes)
        _refused(hook, 0x259982e5, _liquidityArgs(key), refusal);
        SwapParams memory swap = SwapParams({zeroForOne: true, amountSpecified: -1, sqrtPriceLimitX96: 0});
        // beforeSwap(address,(address,address,uint24,int24,address),(bool,int256,uint160),bytes)
        _refused(hook, 0x575e24b4, abi.encode(stranger, key, swap, bytes("")), refusal);
    }

    function _liquidityArgs(PoolKey memory key) internal view returns (bytes memory) {
        ModifyLiquidityParams memory change;
        return abi.encode(stranger, key, change, bytes(""));
    }

    function _checkBeforeInitialize(address hook, PoolKey memory key) internal {
        bytes memory data = _called(
            hook, Addresses.POOL_MANAGER, 0xdc98354e, abi.encode(address(factory_), key, uint160(1 << 96)), WORD
        );
        assertEq(data, abi.encode(bytes4(0xdc98354e)), "beforeInitialize");
    }

    /// @dev A view answers with exactly length bytes
    function _read(address target, bytes4 selector, bytes memory args, uint256 length)
        internal
        view
        returns (bytes memory data)
    {
        bool ok;
        (ok, data) = target.staticcall(abi.encodePacked(selector, args));
        assertTrue(ok, vm.toString(abi.encodePacked(selector)));
        assertEq(data.length, length, vm.toString(abi.encodePacked(selector)));
    }

    /// @dev caller's call succeeds and answers with exactly length bytes
    function _called(address target, address caller, bytes4 selector, bytes memory args, uint256 length)
        internal
        returns (bytes memory data)
    {
        vm.prank(caller);
        bool ok;
        (ok, data) = target.call(abi.encodePacked(selector, args));
        assertTrue(ok, vm.toString(abi.encodePacked(selector)));
        assertEq(data.length, length, vm.toString(abi.encodePacked(selector)));
    }

    /// @dev _called, made inside a v4 lock as the keeper's operations are
    function _calledInLock(address target, address caller, bytes4 selector, bytes memory args, uint256 length)
        internal
        returns (bytes memory)
    {
        return IPoolManager(Addresses.POOL_MANAGER).unlock(abi.encode(target, caller, selector, args, length));
    }

    /// @dev A stranger's call answers with exactly this revert
    function _refused(address target, bytes4 selector, bytes memory args, bytes memory reason) internal {
        vm.prank(stranger);
        (bool ok, bytes memory data) = target.call(abi.encodePacked(selector, args));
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
