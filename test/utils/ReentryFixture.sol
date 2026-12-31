// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {console} from "@forge-std/console.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {HostileFiat, DoorProbe, SsammSeller} from "test/utils/HostileFiat.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice One currency admitted against a hostile rwaFiat, with the real vault, lens, keeper and a role-less
/// probe, plus the table of every external write of the core and the keeper that a hostile callee can try
/// @dev The rwaFiat sits at a fixed address, above or below every FT, so a suite runs once per leg order of the
/// ssAMM. A lock of one day keeps every warp inside the fixture oracle's freshness window.
abstract contract ReentryFixture is ForkFixture {
    uint256 internal constant FLOAT = 1_000_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant JOIN_FT = 100e18; // 18d
    uint256 internal constant JOIN_FIAT = 100e6; // 6d
    uint256 internal constant GUARANTOR_FT = 1_000e18; // 18d
    uint256 internal constant GUARANTOR_FIAT = 1_000e6; // 6d

    /// @dev The core's doors that carry nonReentrant, the other external writes it has, and the keeper's.
    /// `_doors` fills exactly this many rows, and a miscount reverts.
    uint256 internal constant CORE_GUARDED_DOORS = 24;
    uint256 internal constant CORE_OTHER_DOORS = 19;
    uint256 internal constant KEEPER_DOORS = 15;
    uint256 internal constant LEDGER_CAPACITY = 64;
    uint256 internal constant READ_CAPACITY = 40;
    /// @dev The most reads made in one callback where a payout forwards a capped amount of gas to the token
    uint256 internal constant READ_CHUNK = 6;

    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    VifiUSDC internal vault;
    ViFiLens internal lens;
    HostileFiat internal fiat;
    DoorProbe internal probe;
    ssAMMHook internal hook;
    bytes32 internal id;
    address internal guarantor = makeAddr("guarantor");

    /// @dev One external write a hostile callee tries, and the revert it must meet while the core's guard is held
    /// and another address holds the PoolManager lock
    struct Door {
        string name;
        address target;
        bytes data;
        bytes heldRevert;
    }

    /// @dev A list of named figures, so two states compare field by field with a readable failure
    struct Ledger {
        string[] names;
        uint256[] values;
        uint256 n;
    }

    /// @dev What a batch of reads returned: one digest of (success, returned bytes) per read
    struct ReadOutcome {
        bytes32[] digests;
    }

    /// @dev The reads a callee makes: each is a call, and `guarded` marks the ones that refuse inside a core door
    struct ReadSet {
        string[] names;
        DoorProbe.Call[] calls;
        bool[] guarded;
        uint256 n;
    }

    /// @dev Where the rwaFiat lives: above every FT address, so the FT is currency0, or below, so it is currency1
    function _fiatAddress() internal pure virtual returns (address);

    function setUp() public virtual override {
        super.setUp();
        hookTau = 1 days;
        metaVifi = _deployGovernedCore(RR_MAX);
        vault = newVault(address(metaVifi), Addresses.USDC, metaVifi.governance(), 1 days, 2 days);
        metaVifi.setVault(address(vault));
        factory = _deployFactory(metaVifi);
        metaVifi.setFactory(address(factory));
        _deployKeeper(metaVifi, factory);
        lens = _deployLens(metaVifi);

        fundUSDC(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), FLOAT);
        vault.deposit(FLOAT, lp);
        vm.stopPrank();

        deployCodeTo("test/utils/HostileFiat.sol:HostileFiat", _fiatAddress());
        fiat = HostileFiat(_fiatAddress());
        probe = new DoorProbe();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Currency setup                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _params() internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: "NGN",
            rwaFiat: address(fiat),
            rateSource: _gateFor("NGN"),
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
            vpammTickSpacing: 60
        });
    }

    /// @dev The Issuer funds the genesis with the hostile token, through Permit2, as an Issuer can choose to
    function _fundIssuer(ViFiFactory.CurrencyParams memory p) internal returns (VifiKeeper.IssuerPermit memory) {
        fiat.mint(issuer, 1e30);
        _approvePermit2(issuer, address(fiat));
        return _seedPermit(p, type(uint256).max, type(uint256).max);
    }

    function _createCurrency() internal {
        ViFiFactory.CurrencyParams memory p = _params();
        VifiKeeper.IssuerPermit memory permit = _fundIssuer(p);
        id = keccak256(bytes(p.currencyName));
        keeper.createCurrency(p, permit);
        hook = ssAMMHook(address(metaVifi.currency(id).ssammKey.hooks));
    }

    /// @dev Funds `who` with both legs and approves the keeper for them
    function _fund(address who) internal {
        IERC20 ft = IERC20(address(metaVifi.currency(id).ft));
        deal(address(ft), who, GUARANTOR_FT);
        fiat.mint(who, GUARANTOR_FIAT);
        vm.startPrank(who);
        ft.approve(address(keeper), type(uint256).max);
        fiat.approve(address(keeper), type(uint256).max);
        vm.stopPrank();
    }

    /// @dev The guarantor's deposit through the keeper
    function _join() internal returns (uint256 shares) {
        vm.prank(guarantor);
        shares = keeper.addLiquidity(id, JOIN_FT, JOIN_FIAT, 1);
    }

    /// @dev Every share of `who` into the cooldown, then past it. Returns the shares moved
    function _requestExit(address who) internal returns (uint256 shares) {
        shares = hook.shares(who);
        vm.prank(who);
        keeper.requestRemoveLiquidity(id, shares);
    }

    function _terminate() internal {
        metaVifi.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(metaVifi.currency(id).terminated, "the currency closed");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The doors                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _guardRevert() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
    }

    function _coreRole(address actor, bytes memory data) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, actor, bytes4(data));
    }

    /// @dev A door whose terminated-currency gate comes before its role gate: a terminated currency refuses it
    /// first
    function _liveRole(address actor, bytes memory data) internal view returns (bytes memory) {
        if (metaVifi.currency(id).terminated) {
            return abi.encodeWithSelector(Errors.Core__CurrencyTerminated.selector, id);
        }
        return _coreRole(actor, data);
    }

    function _keeperRole(address actor, bytes memory data) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(Errors.Keeper__NotAuthorized.selector, actor, bytes4(data));
    }

    function _door(string memory name, address target, bytes memory data, bytes memory heldRevert)
        internal
        pure
        returns (Door memory)
    {
        return Door({name: name, target: target, data: data, heldRevert: heldRevert});
    }

    /// @dev Every external write of the core and the keeper, called by `actor`, who holds no role. The revert is
    /// the one each meets while the core's guard is held and another address holds the PoolManager lock:
    /// the guard where it comes first, the role gate where that comes first, the PoolManager's own refusal for
    /// the keeper doors that open a lock.
    function _doors(address actor) internal view returns (Door[] memory ds) {
        ds = new Door[](CORE_GUARDED_DOORS + CORE_OTHER_DOORS + KEEPER_DOORS);
        uint256 n = _guardedCoreDoors(ds, 0, actor);
        n = _otherCoreDoors(ds, n, actor);
        n = _keeperDoors(ds, n, actor);
        require(n == ds.length, "door count");
    }

    /// @dev A well-formed call whose arguments are all zero, so the door's own gate is the first thing to refuse it
    function _registerCurrencyData() internal view returns (bytes memory) {
        DataTypes.Currency memory emptyCurrency;
        GenesisMath.Genesis memory emptyGenesis;
        return abi.encodeCall(MetaVifi.registerCurrency, (id, emptyCurrency, emptyGenesis, 0));
    }

    function _createCurrencyData() internal pure returns (bytes memory) {
        ViFiFactory.CurrencyParams memory emptyParams;
        VifiKeeper.IssuerPermit memory emptyPermit;
        return abi.encodeCall(VifiKeeper.createCurrency, (emptyParams, emptyPermit));
    }

    /// @dev The core's doors that carry nonReentrant, guard first except where a role gate comes before it
    function _guardedCoreDoors(Door[] memory ds, uint256 n, address actor) internal view returns (uint256) {
        bytes memory guard = _guardRevert();
        address m = address(metaVifi);
        bytes memory d;

        // The core's doors that carry nonReentrant, guard first.
        ds[n++] = _door("putFloat", m, abi.encodeCall(MetaVifi.putFloat, (1)), guard);
        ds[n++] = _door("drawFloat", m, abi.encodeCall(MetaVifi.drawFloat, (1)), guard);
        ds[n++] = _door("accrueManagerFee", m, abi.encodeCall(MetaVifi.accrueManagerFee, (1)), guard);
        ds[n++] = _door("collectManagerFee", m, abi.encodeCall(MetaVifi.collectManagerFee, (actor, 1)), guard);
        ds[n++] = _door("reserveFloat", m, abi.encodeCall(MetaVifi.reserveFloat, (1)), guard);
        ds[n++] = _door("releaseFloat", m, abi.encodeCall(MetaVifi.releaseFloat, (1)), guard);
        ds[n++] = _door("addDepth", m, abi.encodeCall(MetaVifi.addDepth, (id, 1)), guard);
        ds[n++] = _door("removeDepth", m, abi.encodeCall(MetaVifi.removeDepth, (id, 1)), guard);
        ds[n++] = _door("convertExcessHeadroom", m, abi.encodeCall(MetaVifi.convertExcessHeadroom, (id)), guard);
        ds[n++] = _door("deployIdle", m, abi.encodeCall(MetaVifi.deployIdle, (address(1), 1)), guard);
        ds[n++] = _door("realizeForLoss", m, abi.encodeCall(MetaVifi.realizeForLoss, ()), guard);
        ds[n++] = _door("declareTermination", m, abi.encodeCall(MetaVifi.declareTermination, (id)), guard);
        ds[n++] = _door("claimFiat", m, abi.encodeCall(MetaVifi.claimFiat, (id, 1)), guard);
        ds[n++] = _door("claimRent", m, abi.encodeCall(MetaVifi.claimRent, (id, actor)), guard);
        ds[n++] = _door("addLiquidity", m, abi.encodeCall(MetaVifi.addLiquidity, (id, actor, 0, 0, 0)), guard);
        ds[n++] = _door("removeLiquidity", m, abi.encodeCall(MetaVifi.removeLiquidity, (id, actor, 0, 0)), guard);
        ds[n++] = _door("claimBook", m, abi.encodeCall(MetaVifi.claimBook, (id, actor)), guard);
        ds[n++] = _door("sweepssAMM", m, abi.encodeCall(MetaVifi.sweepssAMM, (id)), guard);
        ds[n++] = _door("enforceTermination", m, abi.encodeCall(MetaVifi.enforceTermination, (id)), guard);
        ds[n++] = _door("markYield", m, abi.encodeCall(MetaVifi.markYield, ()), guard);
        ds[n++] = _door("writeDown", m, abi.encodeCall(MetaVifi.writeDown, (address(1), 1, bytes32(0))), guard);
        ds[n++] = _door("expansion", m, abi.encodeCall(MetaVifi.expansion, (id, -1, actor, "")), guard);
        ds[n++] = _door("contraction", m, abi.encodeCall(MetaVifi.contraction, (id, -1, actor, "")), guard);
        // The role gate comes before the guard here.
        d = abi.encodeCall(MetaVifi.recoverRetiredVenue, (address(1)));
        ds[n++] = _door("recoverRetiredVenue", m, d, _coreRole(actor, d));
        require(n == CORE_GUARDED_DOORS, "guarded door count");
        return n;
    }

    /// @dev The core's other external writes: role gated, factory only, keeper only, or the hook's own call
    function _otherCoreDoors(Door[] memory ds, uint256 n, address actor) internal view returns (uint256) {
        address m = address(metaVifi);
        bytes memory d;
        d = abi.encodeCall(MetaVifi.pause, (true, bytes32(0), 1));
        ds[n++] = _door("pause", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.cosignTermination, (id));
        ds[n++] = _door("cosignTermination", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.setVault, (address(1)));
        ds[n++] = _door("setVault", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.setFactory, (address(1)));
        ds[n++] = _door("setFactory", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.setKeeper, (address(1)));
        ds[n++] = _door("setKeeper", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.listAdapter, (address(1), DataTypes.AdmissionParams(0, 0, 0, 0, 0, 0, 0)));
        ds[n++] = _door("listAdapter", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.stepAdapterCap, (address(1), 1, 1, 1));
        ds[n++] = _door("stepAdapterCap", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.delistAdapter, (address(1)));
        ds[n++] = _door("delistAdapter", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.forceDelistAdapter, (address(1)));
        ds[n++] = _door("forceDelistAdapter", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.pushToHub, (id, 1));
        ds[n++] = _door("pushToHub", m, d, _liveRole(actor, d));
        d = abi.encodeCall(MetaVifi.pullFromHub, (id, 1));
        ds[n++] = _door("pullFromHub", m, d, _liveRole(actor, d));
        d = abi.encodeCall(MetaVifi.deployHubToHeadroom, (id, 1));
        ds[n++] = _door("deployHubToHeadroom", m, d, _liveRole(actor, d));
        d = abi.encodeCall(MetaVifi.setOtcPrices, (id, 1, 1));
        ds[n++] = _door("setOtcPrices", m, d, _liveRole(actor, d));
        d = abi.encodeCall(MetaVifi.setOtcFloors, (id, 1, 1));
        ds[n++] = _door("setOtcFloors", m, d, _liveRole(actor, d));
        ds[n++] = _door(
            "registerCurrency", m, _registerCurrencyData(), abi.encodeWithSelector(Errors.Core__NotFactory.selector)
        );
        ds[n++] = _door(
            "requestRemoveLiquidity",
            m,
            abi.encodeCall(MetaVifi.requestRemoveLiquidity, (id, actor, 1)),
            abi.encodeWithSelector(Errors.Core__NotKeeper.selector)
        );
        d = abi.encodeCall(MetaVifi.syncTheta, (id));
        ds[n++] = _door("syncTheta", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.setThetaMin, (id, THETA_MIN));
        ds[n++] = _door("setThetaMin", m, d, _coreRole(actor, d));
        d = abi.encodeCall(MetaVifi.setAlphaBps, (id, 1));
        ds[n++] = _door("setAlphaBps", m, d, _liveRole(actor, d));
        require(n == CORE_GUARDED_DOORS + CORE_OTHER_DOORS, "core door count");
        return n;
    }

    /// @dev The keeper's doors: role gated, or a lock of their own, which the PoolManager refuses while one is open
    function _keeperDoors(Door[] memory ds, uint256 n, address actor) internal view returns (uint256) {
        bytes memory d;
        address k = address(keeper);
        bytes memory locked = abi.encodeWithSelector(IPoolManager.AlreadyUnlocked.selector);
        d = _createCurrencyData();
        ds[n++] = _door("keeper.createCurrency", k, d, _keeperRole(actor, d));
        d = abi.encodeCall(VifiKeeper.addDepth, (id, 1, 0, 0));
        ds[n++] = _door("keeper.addDepth", k, d, _keeperRole(actor, d));
        d = abi.encodeCall(VifiKeeper.removeDepth, (id, 1));
        ds[n++] = _door("keeper.removeDepth", k, d, _keeperRole(actor, d));
        ds[n++] = _door("keeper.realizeForLoss", k, abi.encodeCall(VifiKeeper.realizeForLoss, ()), locked);
        ds[n++] = _door("keeper.markYield", k, abi.encodeCall(VifiKeeper.markYield, ()), locked);
        d = abi.encodeCall(VifiKeeper.writeDown, (address(1), 1, bytes32(0)));
        ds[n++] = _door("keeper.writeDown", k, d, _keeperRole(actor, d));
        ds[n++] = _door(
            "keeper.declareTermination",
            k,
            abi.encodeCall(VifiKeeper.declareTermination, (id)),
            abi.encodeWithSelector(Errors.Keeper__NotCurator.selector, actor)
        );
        ds[n++] = _door("keeper.enforceTermination", k, abi.encodeCall(VifiKeeper.enforceTermination, (id)), locked);
        ds[n++] = _door("keeper.addLiquidity", k, abi.encodeCall(VifiKeeper.addLiquidity, (id, 0, 0, 0)), locked);
        ds[n++] = _door(
            "keeper.requestRemoveLiquidity", k, abi.encodeCall(VifiKeeper.requestRemoveLiquidity, (id, 1)), locked
        );
        ds[n++] = _door("keeper.removeLiquidity", k, abi.encodeCall(VifiKeeper.removeLiquidity, (id, 0, 0)), locked);
        ds[n++] = _door("keeper.claimBook", k, abi.encodeCall(VifiKeeper.claimBook, (id)), locked);
        ds[n++] = _door("keeper.claimEscrow", k, abi.encodeCall(VifiKeeper.claimEscrow, (id)), locked);
        ds[n++] = _door("keeper.sweepssAMM", k, abi.encodeCall(VifiKeeper.sweepssAMM, (id)), locked);
        ds[n++] = _door(
            "keeper.unlockCallback",
            k,
            abi.encodeCall(VifiKeeper.unlockCallback, ("")),
            abi.encodeWithSelector(Errors.Keeper__NotPoolManager.selector)
        );
        return n;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The books                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _put(Ledger memory l, string memory name, uint256 value) internal pure {
        l.names[l.n] = name;
        l.values[l.n] = value;
        l.n++;
    }

    /// @dev Every ledger and balance a reentry could move: the core's float and books, the currency's whole entry,
    /// the ssAMM's reserves and shares, the PoolManager's claims, the tokens each party holds and the vault.
    /// `extra` is one more party whose balances are read, the caller of a direct door.
    function _books(address extra) internal view returns (Ledger memory l) {
        l = Ledger(new string[](LEDGER_CAPACITY), new uint256[](LEDGER_CAPACITY), 0);
        DataTypes.Currency memory c = metaVifi.currency(id);
        address pm = Addresses.POOL_MANAGER;
        IERC20 usdc = IERC20(Addresses.USDC);
        IERC20 ft = IERC20(address(c.ft));
        IERC20 rwa = IERC20(c.rwaFiat);

        _put(l, "entry sU", c.sU);
        _put(l, "entry zF", c.zF);
        _put(l, "entry zR", c.zR);
        _put(l, "entry hU", c.hU);
        _put(l, "entry qU", c.qU);
        _put(l, "entry bU", c.bU);
        _put(l, "entry xR", c.xR);
        _put(l, "entry bLossU", c.bLossU);
        _put(l, "entry sLossU", c.sLossU);
        _put(l, "entry lockedD", c.lockedD);
        _put(l, "entry terminated", c.terminated ? 1 : 0);
        _put(l, "aU", metaVifi.aU());
        _put(l, "aResU", metaVifi.aResU());
        _put(l, "tU", metaVifi.tU());
        _put(l, "navL", metaVifi.navL());
        _put(l, "nav", metaVifi.nav());
        _put(l, "maxDraw", metaVifi.maxDraw());
        _put(l, "deployableFloat", metaVifi.deployableFloat());
        _put(l, "theta", metaVifi.theta(id));
        _put(l, "rentIndex", metaVifi.rentIndex(id));
        _put(l, "genesisD", metaVifi.genesisDOf(id));
        _put(l, "thetaBreachedAt", metaVifi.thetaBreachedAtOf(id));
        _put(l, "depthNextAt", metaVifi.depthNextAt());
        _put(l, "pendingLossSince", metaVifi.pendingLossSince());
        _put(l, "pausedUntil", metaVifi.pausedUntil());

        (uint256 r0, uint256 r1) = hook.reserves();
        _put(l, "ssAMM reserve0", r0);
        _put(l, "ssAMM reserve1", r1);
        _put(l, "ssAMM totalShares", hook.totalShares());
        _put(l, "ssAMM totalPending", hook.totalPending());
        _put(l, "guarantor shares", hook.shares(guarantor));
        _put(l, "guarantor pending", hook.pendingShares(guarantor));
        _put(l, "issuer shares", hook.shares(issuer));
        _put(l, "issuer pending", hook.pendingShares(issuer));
        _put(l, "hook claim on fiat", IPoolManager(pm).balanceOf(address(hook), uint256(uint160(address(rwa)))));
        _put(l, "hook claim on ft", IPoolManager(pm).balanceOf(address(hook), uint256(uint160(address(ft)))));

        _put(l, "core fiat", rwa.balanceOf(address(metaVifi)));
        _put(l, "pm fiat", rwa.balanceOf(pm));
        _put(l, "hook fiat", rwa.balanceOf(address(hook)));
        _put(l, "issuer fiat", rwa.balanceOf(issuer));
        _put(l, "guarantor fiat", rwa.balanceOf(guarantor));
        _put(l, "probe fiat", rwa.balanceOf(address(probe)));
        _put(l, "extra fiat", rwa.balanceOf(extra));
        _put(l, "core ft", ft.balanceOf(address(metaVifi)));
        _put(l, "pm ft", ft.balanceOf(pm));
        _put(l, "hook ft", ft.balanceOf(address(hook)));
        _put(l, "guarantor ft", ft.balanceOf(guarantor));
        _put(l, "probe ft", ft.balanceOf(address(probe)));
        _put(l, "extra ft", ft.balanceOf(extra));
        _put(l, "ft supply", ft.totalSupply());
        _put(l, "rt supply", c.rt.totalSupply());
        _put(l, "core usdc", usdc.balanceOf(address(metaVifi)));
        _put(l, "pm usdc", usdc.balanceOf(pm));
        _put(l, "probe usdc", usdc.balanceOf(address(probe)));
        _put(l, "extra usdc", usdc.balanceOf(extra));
        _put(l, "vault supply", vault.totalSupply());
        _put(l, "vault assets", vault.totalAssets());
    }

    function _assertSameBooks(Ledger memory a, Ledger memory b, string memory label) internal {
        assertEq(a.n, b.n, string.concat(label, ": ledger length"));
        for (uint256 i = 0; i < a.n; i++) {
            assertEq(a.values[i], b.values[i], string.concat(label, ": ", a.names[i]));
        }
    }

    /// @dev What a sale into the ssAMM left behind: its own output, the reserves, theta and the books
    struct SaleView {
        uint256 sold;
        bool ok;
        bytes err;
        uint256 r0;
        uint256 r1;
        uint256 theta;
        Ledger books;
    }

    function _saleView(SsammSeller seller) internal view returns (SaleView memory v) {
        v.sold = seller.out();
        v.ok = seller.ok();
        v.err = seller.err();
        (v.r0, v.r1) = hook.reserves();
        v.theta = metaVifi.theta(id);
        v.books = _books(address(seller));
    }

    /// @dev `inside` is a sale made from inside a door, `after_` the same sale made in a lock of its own after it
    function _assertSameSale(SaleView memory inside, SaleView memory after_, string memory label) internal {
        assertTrue(inside.ok, string.concat(label, ": the sale ran inside the door"));
        assertEq(inside.err, "", string.concat(label, ": and did not revert"));
        assertGt(inside.sold, 0, string.concat(label, ": and sold something"));
        assertEq(inside.sold, after_.sold, string.concat(label, ": same sale output"));
        assertEq(inside.r0, after_.r0, string.concat(label, ": same reserve 0"));
        assertEq(inside.r1, after_.r1, string.concat(label, ": same reserve 1"));
        assertEq(inside.theta, after_.theta, string.concat(label, ": same theta"));
        _assertSameBooks(inside.books, after_.books, label);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          The reads                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _calls(ReadSet memory r) internal pure returns (DoorProbe.Call[] memory cs) {
        cs = new DoorProbe.Call[](r.n);
        for (uint256 i = 0; i < r.n; i++) {
            cs[i] = r.calls[i];
        }
    }

    function _slice(DoorProbe.Call[] memory cs, uint256 from, uint256 to)
        internal
        pure
        returns (DoorProbe.Call[] memory out)
    {
        out = new DoorProbe.Call[](to - from);
        for (uint256 i = from; i < to; i++) {
            out[i - from] = cs[i];
        }
    }

    /// @dev What the probe's last batch returned, as digests, after checking that every read ran
    function _collect(uint256 n) internal returns (ReadOutcome memory o) {
        assertEq(probe.batchLength(), n, "every read ran");
        o = ReadOutcome(new bytes32[](n));
        for (uint256 i = 0; i < n; i++) {
            o.digests[i] = probe.digestAt(i);
        }
    }

    /// @dev What a read must return inside a door. `pre` is the reads before the door, `fin` right after it.
    /// A read carrying nonReentrantView refuses while the core's guard is held (`held`). Every other read returns
    /// its final value, except the reads in `preNames`, or all of them when `allPre`, which still return their
    /// value from before the door because the door's effect on them has not landed yet. The reads in `transients`
    /// return a value that is neither of the two, because the door has moved part of what they sum.
    struct ReadExpectation {
        ReadOutcome pre;
        ReadOutcome fin;
        bool held;
        bool allPre;
        string[] preNames;
        string[] transients;
    }

    function _inList(string memory name, string[] memory list) internal pure returns (bool) {
        for (uint256 i = 0; i < list.length; i++) {
            if (keccak256(bytes(list[i])) == keccak256(bytes(name))) return true;
        }
        return false;
    }

    /// @dev How many reads the door moves
    function _moved(ReadOutcome memory pre, ReadOutcome memory fin) internal pure returns (uint256 count) {
        for (uint256 i = 0; i < pre.digests.length; i++) {
            if (pre.digests[i] != fin.digests[i]) count++;
        }
    }

    /// @dev `mid` holds the reads `from` onward, as the probe made them inside the door
    function _compareReads(ReadSet memory rs, uint256 from, ReadOutcome memory mid, ReadExpectation memory e) internal {
        bytes32 refused = keccak256(abi.encode(false, _guardRevert()));
        uint256 off;
        for (uint256 i = 0; i < mid.digests.length; i++) {
            uint256 g = from + i;
            if (rs.guarded[g] && e.held) {
                assertEq(mid.digests[i], refused, string.concat(rs.names[g], ": refuses inside a core door"));
                continue;
            }
            if (_inList(rs.names[g], e.transients)) {
                assertTrue(mid.digests[i] != e.pre.digests[g], string.concat(rs.names[g], ": not its value before"));
                assertTrue(mid.digests[i] != e.fin.digests[g], string.concat(rs.names[g], ": not its final value"));
                continue;
            }
            bool fromPre = e.allPre || _inList(rs.names[g], e.preNames);
            bytes32 want = fromPre ? e.pre.digests[g] : e.fin.digests[g];
            if (mid.digests[i] != want) {
                console.log(fromPre ? "not its value before the door:" : "not its final value:", rs.names[g]);
                console.log(mid.digests[i] == e.pre.digests[g] ? "  it is the value before" : "  it is neither");
                off++;
            }
            if (_inList(rs.names[g], e.preNames)) {
                assertTrue(e.pre.digests[g] != e.fin.digests[g], string.concat(rs.names[g], ": the door moves it"));
            }
        }
        assertEq(off, 0, "reads that are not the expected ones");
    }

    function _read(ReadSet memory r, string memory name, address target, bytes memory data, bool guarded)
        internal
        pure
    {
        r.names[r.n] = name;
        r.calls[r.n] = DoorProbe.Call({target: target, data: data});
        r.guarded[r.n] = guarded;
        r.n++;
    }

    /// @dev The reads a priced consumer or an indexer makes of the core, the lens, the ssAMM and the vault.
    /// `nav`, `vaultLiquidity` and the vault's two prices carry nonReentrantView through `nav`, so they refuse
    /// while a core door is open.
    function _reads(address holder) internal view returns (ReadSet memory r) {
        r = ReadSet(new string[](READ_CAPACITY), new DoorProbe.Call[](READ_CAPACITY), new bool[](READ_CAPACITY), 0);
        address m = address(metaVifi);
        address l = address(lens);
        address h = address(hook);
        address v = address(vault);
        _read(r, "core.navL", m, abi.encodeCall(MetaVifi.navL, ()), false);
        _read(r, "core.maxDraw", m, abi.encodeCall(MetaVifi.maxDraw, ()), false);
        _read(r, "core.deployableFloat", m, abi.encodeCall(MetaVifi.deployableFloat, ()), false);
        _read(r, "core.aU", m, abi.encodeWithSignature("aU()"), false);
        _read(r, "core.aResU", m, abi.encodeWithSignature("aResU()"), false);
        _read(r, "core.tU", m, abi.encodeWithSignature("tU()"), false);
        _read(r, "core.currency", m, abi.encodeCall(MetaVifi.currency, (id)), false);
        _read(r, "core.theta", m, abi.encodeCall(MetaVifi.theta, (id)), false);
        _read(r, "core.rentIndex", m, abi.encodeCall(MetaVifi.rentIndex, (id)), false);
        _read(r, "core.terminationPending", m, abi.encodeCall(MetaVifi.terminationPending, ()), false);
        _read(r, "core.residualDepth", m, abi.encodeCall(MetaVifi.residualDepth, (id)), false);
        _read(r, "core.navLP", m, abi.encodeCall(MetaVifi.navLP, (id)), false);
        _read(r, "core.nav", m, abi.encodeCall(MetaVifi.nav, ()), true);
        _read(r, "core.vaultLiquidity", m, abi.encodeCall(MetaVifi.vaultLiquidity, ()), true);
        _read(r, "lens.float", l, abi.encodeCall(ViFiLens.float, ()), false);
        _read(r, "lens.unreservedFloat", l, abi.encodeCall(ViFiLens.unreservedFloat, ()), false);
        _read(r, "lens.bufferFloor", l, abi.encodeCall(ViFiLens.bufferFloor, ()), false);
        _read(r, "lens.books", l, abi.encodeCall(ViFiLens.books, (id)), false);
        _read(r, "lens.cU", l, abi.encodeCall(ViFiLens.cU, (id)), false);
        _read(r, "lens.pR", l, abi.encodeCall(ViFiLens.pR, (id)), false);
        _read(r, "lens.rho", l, abi.encodeCall(ViFiLens.rho, (id)), false);
        _read(r, "lens.rr", l, abi.encodeCall(ViFiLens.rr, (id)), false);
        _read(r, "lens.liquidCapacity", l, abi.encodeCall(ViFiLens.liquidCapacity, (id)), false);
        _read(r, "lens.lambda", l, abi.encodeCall(ViFiLens.lambda, (id)), false);
        _read(r, "lens.realizationShare", l, abi.encodeCall(ViFiLens.realizationShare, (id)), false);
        _read(r, "hook.reserves", h, abi.encodeCall(ssAMMHook.reserves, ()), false);
        _read(r, "hook.totalShares", h, abi.encodeWithSignature("totalShares()"), false);
        _read(r, "hook.shares", h, abi.encodeWithSignature("shares(address)", holder), false);
        _read(r, "hook.pendingShares", h, abi.encodeWithSignature("pendingShares(address)", holder), false);
        _read(r, "hook.claimableRent", h, abi.encodeCall(ssAMMHook.claimableRent, (holder)), false);
        _read(r, "vault.sharePrice", v, abi.encodeCall(VifiUSDC.sharePrice, ()), true);
        _read(r, "vault.totalAssets", v, abi.encodeCall(VifiUSDC.totalAssets, ()), true);
    }
}
