// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {Test} from "@forge-std/Test.sol";
import {VmSafe} from "@forge-std/Vm.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {vpAMMHook} from "src/hooks/vpAMMHook.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {Claims} from "@reclaim/Claims.sol";
import {StringUtils} from "@reclaim/StringUtils.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AccessManager} from "@openzeppelin/contracts/access/manager/AccessManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Permit2Digest} from "script/helpers/Permit2Digest.sol";
import {DateText} from "test/utils/DateText.sol";
import {newOracleGate} from "test/utils/OracleCoreStub.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Pinned Base mainnet fork plus funded actors. Every POC test that needs a fork
/// inherits this - 49 of the suite's 55. The exception is `test/Tokens.t.sol`, which is
/// plain `Test` over FT and RT and selects no fork.
/// @dev The block is pinned so a rerun is reproducible: the sUSDS price is block-dependent.
/// @dev Deliberate departure from the documented `vm.envOr`-and-skip fork pattern
/// (foundry.toml's `[rpc_endpoints]` comment): there, fork tests are a subset of the
/// suite, so skipping when the RPC is unset still leaves a meaningful green run.
/// Here every test that inherits this fixture forks - skipping would let almost the
/// whole suite report green while asserting nothing, and a misconfigured CI run would
/// read as success. Failing loudly on an unset `RPC_BASE` is correct for this fixture
/// specifically.
abstract contract ForkFixture is Test {
    using PoolIdLibrary for PoolKey;
    /// @dev Canon's `RR^max` (`core-maths.md:419`) for every core the suite constructs, WAD:
    /// the reserve-ratio cap `convertExcessHeadroom` (P5) harvests above. Canon fixes no
    /// value for it — it is a Curator parameter inside deploy-time bounds (Definition 6) —
    /// so this is a fixture choice, not a protocol constant.
    /// @dev A GENESIS AT `zeta = 0.5` OPENS ABOVE IT, DELIBERATELY. Definition 10 gives
    /// `S_U = Delta^gen_U` against `S_R = (1-zeta)Delta^gen_U`, so `RR = 1/(1-zeta) = 2`
    /// at every genesis in this suite — above 1.5, which means P5 has real excess to harvest
    /// from any suite's fixture rather than needing a state built for it. `Headroom.t.sol`
    /// deploys its own core at `RR^max = 2` where it needs the at-the-cap boundary instead.
    uint256 internal constant RR_MAX = 1.5e18;

    /// @dev The test witness `_bindTestWitness` registers, and the one request its proofs carry.
    uint256 internal constant TEST_WITNESS_KEY = 0xA11CE;
    string internal constant TEST_PROOF_REQUEST =
        '{"url":"https://test.example/fx","method":"GET","responseMatches":[]}';

    /// @dev Canon's fee rate `gamma` (`core-maths.md:107`) for every currency the suite
    /// registers, WAD — and it is ZERO, so every figure asserted outside `Fees.t.sol` is a
    /// fee-free one: `S_U` still rises by the whole `Delta^in_U`, and `Q_U`/`B_U` stay empty.
    /// @dev A FIXTURE DEFAULT, NOT A PROTOCOL CONSTANT. Canon fixes no value for `gamma` any
    /// more than it does for `RR^max`; zero is chosen here so the suites written before the fee
    /// existed keep measuring exactly what they measured, and `Fees.t.sol` names its own rate
    /// per currency rather than moving this one.
    uint256 internal constant GAMMA = 0;

    /// @dev Canon's `alpha` share in bps, `alpha + beta = 1` (`:107`). Inert at `GAMMA = 0` —
    /// there is no fee to split — and named rather than inlined so the literal in every fixture
    /// reads as the parameter it is. `Fees.t.sol` is where the split is actually exercised.
    uint256 internal constant ALPHA_BPS = 10_000;

    /// @dev The Guardian pause ceiling every core the suite constructs is built with, seconds.
    /// Canon's G-49 range is `[0, 7d]` and this is its top, so a suite that never mentions the
    /// pause is never constrained by it. `Pause.t.sol` builds its own core at a TIGHTER value,
    /// which is what lets it tell the configured bound and the compiled one apart.
    uint256 internal constant PAUSE_MAX = 7 days;

    /// @dev The Allocator defend window every core the suite constructs is built with, seconds:
    /// canon's own value, which is also the compiled floor. `Headroom.t.sol` is where the cap it
    /// measures is actually exercised.
    uint256 internal constant DEFEND_WINDOW = 1 days;

    /// @dev Canon's Allocator defend cap, bps, for every core the suite constructs: the compiled
    /// ceiling itself, so a suite that never mentions the cap measures canon's own 25%.
    /// `Headroom.t.sol` builds a core at a TIGHTER value where it needs to prove config binds.
    uint256 internal constant DEFEND_CAP_BPS = 2_500;

    /// @dev The theta floor default (a fraction of the genesis invariant), its band and the grace window,
    /// the figures `config.toml` and the currency configs carry. The suite runs at the committed values
    /// so a test that trips the rule door trips the deployed one.
    uint256 internal constant THETA_MIN = 0.1e18;
    uint256 internal constant THETA_MIN_FLOOR = 0.01e18;
    uint256 internal constant THETA_MIN_CEILING = 0.5e18;
    uint256 internal constant GRACE_WINDOW = 7 days;
    uint256 internal constant GRACE_WINDOW_FLOOR = 1 days;
    uint256 internal constant GRACE_WINDOW_CEILING = 30 days;
    /// @dev The committed `[governance.windows]` `pending_loss_window`.
    uint256 internal constant PENDING_LOSS_WINDOW = 7 days;

    /// @dev Canon's `gamma_max` (G-48), WAD, for every `ViFiFactory` the suite constructs: the
    /// compiled ceiling itself, so a suite that registers at the fixture's `GAMMA = 0` is never
    /// constrained by it and `Fees.t.sol` can drive the boundary directly.
    uint256 internal constant MAX_GAMMA = 5e16;

    /// @dev NGN per USD, 18 decimals, in the oracle gate fixture.
    uint256 internal constant NGN_GENESIS_RATE = 1_333_013_410_114_905_755_951;

    /// @dev Canon's commitment lock `tau` (D117), seconds, for every ssAMM hook the suite mines:
    /// canon's default, "default 7d, min 1d" (`core-maths.md:514`).
    uint256 internal constant SSAMM_TAU = 7 days;

    /// @dev Every actor's private key, recorded by the `makeAddrAndKey` override below, so any
    /// address a suite makes can sign the Permit2 permits the keeper redeems.
    mapping(address who => uint256 key) internal keyOf;

    /// @dev The next Permit2 nonce the fixture signs with. Permit2's nonces are unordered, so
    /// one counter serves every signer.
    uint256 internal permitNonce;

    address internal issuer = makeAddr("issuer");
    address internal lp = makeAddr("lp");

    /// @dev Where the next hook mine resumes. See `_deployHookFor` for why it is not reset.
    uint256 internal hookSalt;
    OracleGate internal oracleGate;

    /// @notice The governance layer of the most recently deployed core, for a test that needs to
    /// prank a role or read the role table. A suite that never mentions governance can ignore it.
    VifiGovernance internal governance;

    /// @notice The lock opener of the most recently deployed core (D104): genesis, depth,
    /// realization and termination all run through it. `_deployKeeper` sets it.
    VifiKeeper internal keeper;

    function setUp() public virtual {
        vm.createSelectFork("base", _forkBlock());
    }

    /// @dev The block the fork starts at. A suite that must read the chain as it is now overrides it
    function _forkBlock() internal virtual returns (uint256) {
        return Addresses.FORK_BLOCK;
    }

    function _fixtureGate() internal returns (OracleGate) {
        if (address(oracleGate) == address(0)) oracleGate = _newFixtureGate();
        return oracleGate;
    }

    /// @dev Kept out of line so each caller stays inside the compiler's stack limit.
    function _newFixtureGate() private returns (OracleGate) {
        return newOracleGate(address(new AccessManager(address(this))));
    }

    /// @dev The test's one OracleGate, created on first use like the chain's. Each currency is
    /// admitted once at the fixture genesis rate and bound to a placeholder proof request, which the
    /// factory requires; these tests publish no proofs.
    function _gateFor(string memory currencyName) internal returns (address) {
        _fixtureGate();
        bytes32 id = keccak256(bytes(currencyName));
        if (oracleGate.rate(id) == 0) {
            oracleGate.registerCurrency(
                id, NGN_GENESIS_RATE, DataTypes.OracleGuardParams(1_000, 2_500, 1 days, 1 days, 3 days)
            );
            oracleGate.bindProofRequest(
                id,
                DataTypes.RateProofRequestParams(
                    address(this),
                    DataTypes.SourceDateFormat.MonthNameDayYear,
                    7 days,
                    "https://test.example/",
                    keccak256("fixture")
                )
            );
        }
        return address(oracleGate);
    }

    function _mockOracleRate(address gate, bytes32 id, uint256 rate) internal {
        vm.mockCall(gate, abi.encodeCall(IRateSource.rate, (id)), abi.encode(rate));
    }

    /// @dev The fixture gate's currency bound to a local Reclaim verifier with one test witness, so a
    /// test can publish real proofs through OracleZk.
    function _bindTestWitness(bytes32 id) internal {
        Reclaim verifier = new Reclaim();
        Reclaim.Witness[] memory witnesses = new Reclaim.Witness[](1);
        witnesses[0] = Reclaim.Witness(vm.addr(TEST_WITNESS_KEY), "test-only");
        verifier.addNewEpoch(witnesses, 1);
        oracleGate.bindProofRequest(
            id,
            DataTypes.RateProofRequestParams(
                address(verifier),
                DataTypes.SourceDateFormat.MonthNameDayYear,
                7 days,
                "https://test.example/",
                keccak256(bytes(TEST_PROOF_REQUEST))
            )
        );
    }

    /// @dev A proof of the test request for `id`, rate `wad`, signed at `timestamp` by the test witness.
    function _testRateProof(bytes32 id, uint256 wad, uint32 timestamp) internal view returns (bytes memory) {
        Reclaim.Proof memory proof;
        string memory context = string.concat(
            '{"extractedParameters":{"rate":"',
            _testRateText(wad),
            '","date":"',
            DateText.format(timestamp),
            '"},"providerHash":"0x01"}'
        );
        proof.claimInfo = Claims.ClaimInfo("http", TEST_PROOF_REQUEST, context);
        (address verifier,,) = OracleZk(oracleGate.zk()).proofRequests(id);
        proof.signedClaim.claim = Claims.CompleteClaimData({
            identifier: Claims.hashClaimInfo(proof.claimInfo),
            owner: address(this),
            timestampS: timestamp,
            epoch: Reclaim(verifier).currentEpoch()
        });
        bytes memory content = Claims.serialise(proof.signedClaim.claim);
        bytes32 digest = keccak256(
            abi.encodePacked("\x19Ethereum Signed Message:\n", StringUtils.uint2str(content.length), content)
        );
        (uint8 v, bytes32 r, bytes32 sig) = vm.sign(TEST_WITNESS_KEY, digest);
        proof.signedClaim.signatures = new bytes[](1);
        proof.signedClaim.signatures[0] = abi.encodePacked(r, sig, v);
        return abi.encode(proof);
    }

    /// @dev The page text for an 18-decimal rate.
    function _testRateText(uint256 wad) internal pure returns (string memory) {
        bytes memory fraction = bytes(vm.toString(wad % 1e18 + 1e18));
        bytes memory digits = new bytes(18);
        for (uint256 i = 0; i < 18; i++) {
            digits[i] = fraction[i + 1];
        }
        return string.concat(vm.toString(wad / 1e18), ".", string(digits));
    }

    function _rateSourceFor(string memory currencyName, address ngnGate) internal returns (address) {
        return keccak256(bytes(currencyName)) == keccak256("NGN") ? ngnGate : _gateFor(currencyName);
    }

    /// @notice A `VifiGovernance` appointing one address to all five roles.
    /// @dev THE SINGLE-HOLDER SHAPE IS WHAT KEEPS THE SUITE ABOUT WHAT IT IS ABOUT. Before M11
    /// every privileged door took one `deployer` key, and every suite drove them from the test
    /// contract. Appointing that same address to all five roles preserves exactly that, so a
    /// test about the impairment waterfall does not acquire an opinion about role separation.
    /// The role BOUNDARIES are asserted in `test/GovernanceGates.t.sol`, against a deployment
    /// that holds five distinct addresses -- which is the only place they belong.
    /// @dev A FRESH ONE PER CORE, because `bindMetaVifi` is write-once: a suite that deploys two
    /// cores needs two role tables, and sharing one would silently leave the second core's
    /// selectors at the `ADMIN_ROLE` default.
    function _deployGovernance(address holder) internal returns (VifiGovernance) {
        return new VifiGovernance(
            VifiGovernance.Appointment({
                admin: holder, owner: holder, curator: holder, allocator: holder, guardian: holder
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
    }

    /// @notice A fresh core with its governance deployed, wired and bound, driven by this test
    /// contract. The rung every suite that used to call `new MetaVifi(...)` now stands on.
    function _deployGovernedCore(uint256 rrMax) internal returns (MetaVifi metaVifi) {
        return _deployGovernedCore(rrMax, PAUSE_MAX);
    }

    /// @notice A read lens over the core under test. The capacity and realization getters live here now.
    function _deployLens(MetaVifi metaVifi) internal returns (ViFiLens) {
        return new ViFiLens(metaVifi);
    }

    function _deployGovernedCore(uint256 rrMax, uint256 pauseMax) internal returns (MetaVifi metaVifi) {
        governance = _deployGovernance(address(this));
        address implementation = address(_newImplementation(address(governance), rrMax, pauseMax, DEFEND_CAP_BPS));
        metaVifi = MetaVifi(CoreProxy.wrap(implementation, _rampParams()));
        governance.bindMetaVifi(address(metaVifi));
    }

    /// @dev The constructor alone, with this contract as upgrader. A second `new MetaVifi` site in one test
    /// contract can pass the via-IR stack limit, so a suite that varies these arguments calls this.
    function _newImplementation(address gov, uint256 rrMax, uint256 pauseMax, uint256 capBps)
        internal
        returns (MetaVifi)
    {
        return new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            rrMax,
            gov,
            pauseMax,
            DEFEND_WINDOW,
            capBps,
            _terminationParams(),
            address(this)
        );
    }

    /// @notice The same rung for the suites that drive `MetaVifiHarness`. Identical wiring; the
    /// harness only adds test-only reads of internals the production surface does not expose.
    function _deployGovernedHarness(uint256 rrMax) internal returns (MetaVifiHarness metaVifi) {
        governance = _deployGovernance(address(this));
        metaVifi = MetaVifiHarness(
            CoreProxy.wrap(
                address(
                    new MetaVifiHarness(
                        Addresses.USDC,
                        Addresses.POOL_MANAGER,
                        rrMax,
                        address(governance),
                        PAUSE_MAX,
                        DEFEND_WINDOW,
                        DEFEND_CAP_BPS,
                        _terminationParams()
                    )
                ),
                _rampParams()
            )
        );
        governance.bindMetaVifi(address(metaVifi));
    }

    /// @notice A keeper for `metaVifi` and `factory`, bound on the most recent governance. Deploy it
    /// after the factory: the keeper's `createCurrency` calls the factory inside its lock.
    /// @dev IT BINDS THE KEEPER TO THE CORE TOO, with the one-shot `setKeeper` a deployment sends:
    /// the core's keeper doors and the factory's `createCurrency` admit that address alone.
    /// @dev IT ALSO FUNDS THE ISSUER'S GENESIS STAKE AND SEED (D116). `createCurrency` pulls both
    /// from the Issuer inside its lock, through the Issuer's signed Permit2 consent (`_admit`), so
    /// the fixture's Issuer holds `ISSUER_USDC` of USDC and `ISSUER_CNGN` of cNGN and has approved
    /// Permit2 for all of both. A suite that registers against another rwaFiat, or names another
    /// Issuer, funds and approves that pair itself.
    function _deployKeeper(MetaVifi metaVifi, ViFiFactory factory) internal returns (VifiKeeper k) {
        k = new VifiKeeper(
            address(governance),
            IPoolManager(Addresses.POOL_MANAGER),
            metaVifi,
            factory,
            ISignatureTransfer(Addresses.PERMIT2)
        );
        governance.bindKeeper(address(k));
        metaVifi.setKeeper(address(k));
        keeper = k;
        fundUSDC(issuer, ISSUER_USDC);
        _approvePermit2(issuer, Addresses.USDC);
        fundCNGN(issuer, ISSUER_CNGN);
        _approvePermit2(issuer, Addresses.CNGN);
    }

    /// @dev Records each actor's key, so `_seedPermit` can sign as anyone
    /// `makeAddr` made.
    function makeAddrAndKey(string memory name) internal override returns (address addr, uint256 key) {
        (addr, key) = super.makeAddrAndKey(name);
        keyOf[addr] = key;
    }

    /// @dev What a wallet does once per token: approve Permit2 for everything.
    function _approvePermit2(address who, address token) internal {
        vm.prank(who);
        IERC20(token).approve(Addresses.PERMIT2, type(uint256).max);
    }

    /// @notice `p.issuer`'s signed consent to fund `p` through the current keeper, with at most
    /// `usdcAmount` of USDC and `rwaAmount` of `p.rwaFiat`, valid for an hour.
    function _seedPermit(ViFiFactory.CurrencyParams memory p, uint256 usdcAmount, uint256 rwaAmount)
        internal
        returns (VifiKeeper.IssuerPermit memory)
    {
        return _seedPermit(keeper, p, usdcAmount, rwaAmount);
    }

    /// @notice The same consent, for a keeper other than the most recent.
    function _seedPermit(VifiKeeper k, ViFiFactory.CurrencyParams memory p, uint256 usdcAmount, uint256 rwaAmount)
        internal
        returns (VifiKeeper.IssuerPermit memory permit)
    {
        permit = VifiKeeper.IssuerPermit({
            usdcAmount: usdcAmount,
            rwaAmount: rwaAmount,
            nonce: permitNonce++,
            deadline: block.timestamp + 1 hours,
            signature: ""
        });
        permit.signature = _signSeed(k, p, _permitted(Addresses.USDC, usdcAmount, p.rwaFiat, rwaAmount), permit);
    }

    /// @notice `p.issuer`'s signature over `permitted` under `permit`'s nonce and deadline. The
    /// keeper redeems USDC then rwaFiat; a test that signs another batch passes it here.
    function _signSeed(
        VifiKeeper k,
        ViFiFactory.CurrencyParams memory p,
        ISignatureTransfer.TokenPermissions[] memory permitted,
        VifiKeeper.IssuerPermit memory permit
    ) internal returns (bytes memory) {
        return _sign(
            keyOf[p.issuer],
            Permit2Digest.seedDigest(
                block.chainid,
                Addresses.PERMIT2,
                address(k),
                p,
                _genesisRate(p),
                permitted,
                permit.nonce,
                permit.deadline
            )
        );
    }

    /// @notice A two-entry Permit2 batch, in the order given.
    function _permitted(address token0, uint256 amount0, address token1, uint256 amount1)
        internal
        pure
        returns (ISignatureTransfer.TokenPermissions[] memory permitted)
    {
        permitted = new ISignatureTransfer.TokenPermissions[](2);
        permitted[0] = ISignatureTransfer.TokenPermissions({token: token0, amount: amount0});
        permitted[1] = ISignatureTransfer.TokenPermissions({token: token1, amount: amount1});
    }

    /// @notice The rate `p`'s gate holds for it, which the genesis is built at and the Issuer signs.
    /// @dev Zero for a source with no code, which the factory refuses before the permit matters.
    /// The read is a call, so it sets a pending one-time `vm.prank` again for the keeper's call.
    function _genesisRate(ViFiFactory.CurrencyParams memory p) internal returns (uint256 rate) {
        if (p.rateSource.code.length == 0) return 0;
        (VmSafe.CallerMode mode, address sender, address origin) = vm.readCallers();
        rate = IRateSource(p.rateSource).rate(keccak256(bytes(p.currencyName)));
        if (mode == VmSafe.CallerMode.Prank) vm.prank(sender, origin);
    }

    /// @notice Admits `p` through the current keeper, seeded by the Issuer's own signed permit.
    /// @dev A test's `vm.prank` or `vm.expectRevert` still lands on `createCurrency` itself. The
    /// one call before it, `_genesisRate`'s view, sets the prank again and cannot revert.
    function _admit(ViFiFactory.CurrencyParams memory p) internal returns (bytes32) {
        return _admit(keeper, p);
    }

    /// @notice The same admission, through a keeper other than the most recent.
    function _admit(VifiKeeper k, ViFiFactory.CurrencyParams memory p) internal returns (bytes32) {
        // A local, not an argument: the call's ABI encoder is out of stack inside `Mint.t.sol` otherwise.
        VifiKeeper.IssuerPermit memory permit = _seedPermit(k, p, type(uint256).max, type(uint256).max);
        return k.createCurrency(p, permit);
    }

    /// @dev REFUSES A SIGNER WITH CODE ON THE FORK. A `makeAddr` label's key is public, and some
    /// (`bob`, `alice`) are EIP-7702 delegated on Base, so Permit2 would check the signature through
    /// the delegate's EIP-1271 instead of `ecrecover`. Pick another label.
    function _sign(uint256 key, bytes32 digest) internal view returns (bytes memory) {
        require(key != 0, "no key for this signer: make it with makeAddr");
        require(vm.addr(key).code.length == 0, "signer has code on the fork: pick another makeAddr label");
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    /// @dev The cNGN `_deployKeeper` gives the fixture's Issuer for genesis seeds, 6 dp: far more
    /// than any suite's `W_F` pairs with.
    uint256 internal constant ISSUER_CNGN = 1e30;

    /// @dev The USDC `_deployKeeper` gives the fixture's Issuer for genesis stakes, 6 dp: a
    /// billion dollars, far more than any suite's `iota * Delta^gen_U`.
    uint256 internal constant ISSUER_USDC = 1e15;

    /// @dev `deal` writes the balance slot directly; the `true` flag also adjusts
    /// totalSupply, which keeps a token's own invariants intact.
    function fundUSDC(address to, uint256 amount) internal {
        deal(Addresses.USDC, to, amount, true);
    }

    function _terminationParams() internal pure returns (MetaVifi.TerminationParams memory) {
        return MetaVifi.TerminationParams({
            thetaMinFloor: THETA_MIN_FLOOR,
            thetaMinCeiling: THETA_MIN_CEILING,
            graceWindow: GRACE_WINDOW,
            graceWindowFloor: GRACE_WINDOW_FLOOR,
            graceWindowCeiling: GRACE_WINDOW_CEILING,
            pendingLossWindow: PENDING_LOSS_WINDOW
        });
    }

    /// @dev The committed `[ayc.ramp]` values.
    function _rampParams() internal pure returns (DataTypes.RampParams memory) {
        return DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days});
    }

    /// @dev A venue cap far above any deposit a suite makes, USDC 6 dp.
    uint256 internal constant OPEN_CAP = 1_000_000_000e6;

    /// @notice Lists a venue at a cap above the ramp's initial bound.
    /// @dev The suites that call this test payment, marking and silence across venues, not the ramp,
    /// and their AUM is too small for the caps they need. So the core holds enough USDC for the
    /// bound to admit the cap during the listing only, and its balance is then put back. The ramp
    /// itself is tested in `test/lib/AycLibRamp.t.sol`.
    function _listAboveTheRamp(MetaVifi metaVifi, address venue, DataTypes.AdmissionParams memory params) internal {
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(metaVifi));
        deal(
            Addresses.USDC, address(metaVifi), idle + Math.mulDiv(params.exposureCap, 10_000, _rampParams().initialBps)
        );
        metaVifi.listAdapter(venue, params);
        deal(Addresses.USDC, address(metaVifi), idle);
    }

    function fundCNGN(address to, uint256 amount) internal {
        deal(Addresses.CNGN, to, amount, true);
    }

    /// @notice C_U, the convergence purse `S_U - S_R`, USDC 6 dp. The core no longer exposes
    /// `cU(id)`; the read layer owns it, so the suite restates the identity here.
    /// @dev THE IDENTITY IS RESTATED DELIBERATELY, as a differential: a test that read the value
    /// back through the lens could agree with a wrong lens. The literal expectations in the
    /// suites (`GENESIS_BUFFER`, `PROVISION / 2`, ...) are what pin this to canon.
    function _cU(MetaVifi metaVifi, bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (c.sU < sR) revert Errors.Core__HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }

    /// @notice O_R, the rate one entry's own source publishes, WAD. The read layer owns `oR(id)`.
    function _oR(MetaVifi metaVifi, bytes32 id) internal view returns (uint256) {
        return metaVifi.currency(id).rateSource.rate(id);
    }

    /// @notice The pause reads, restated: the lens owns them now.
    function _isPaused(MetaVifi metaVifi, bytes32 id) internal view returns (bool) {
        return block.timestamp < metaVifi.pausedUntil() || block.timestamp < metaVifi.pausedUntilOf(id);
    }

    function _isPausedGlobal(MetaVifi metaVifi) internal view returns (bool) {
        return block.timestamp < metaVifi.pausedUntil();
    }

    /// @notice P_R, rho, D and RR, restated because the core no longer exposes them: the read
    /// layer owns them now. Restated rather than read back through the lens for `_cU`'s reason,
    /// so a test cannot agree with a wrong lens.
    function _pR(MetaVifi metaVifi, bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    function _rho(MetaVifi metaVifi, bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        return VpammReads.rho(c.vpammKey, c.ftIsCurrency0);
    }

    function _dMark(MetaVifi metaVifi, bytes32 id) internal view returns (uint256) {
        return _pR(metaVifi, id) + _rho(metaVifi, id);
    }

    function _rr(MetaVifi metaVifi, bytes32 id) internal view returns (uint256) {
        uint256 sR = metaVifi.currency(id).rt.totalSupply() / USDC_TO_WAD;
        if (sR == 0) return type(uint256).max;
        return Math.mulDiv(metaVifi.currency(id).sU, 1e18, sR);
    }

    /// @dev One mined hook for one pool, a proxy of the core's beacon, through the same `Deploy` library
    /// `script/deploy/DeployCurrencyHooks.s.sol` mines with — a v4 hook's permissions ARE the bottom
    /// 14 bits of its address, and the parameters handed to the miner must
    /// be the ones deployed with or the mined address does not match. Sharing that line with
    /// the deploy script is the point: a fixture with its own copy of the mine proves the
    /// suite's hooks are valid and says nothing about the ones a deployment produces.
    /// @dev `hookSalt` IS A RESUME CURSOR AND IS DELIBERATELY NOT RESET. `HookMiner.find`
    /// restarts at zero on every call and skips matches that already carry code, so mining
    /// the k-th hook of the same `A` rescans the k-1 salts it already used — quadratic, with
    /// a hard wall at k = 9 that `Genesis.t.sol`'s 16-currency ordering probe really hits.
    /// Carrying the cursor forward makes it linear; the `assertEq` below is what proves the
    /// address was mined rather than assumed.
    /// @dev IT LEAVES THE HOOK UNBOUND, which is what every caller that goes on to call
    /// `createCurrency` needs: the factory binds the hook itself, and a second binding reverts
    /// `ssAMM__AlreadyBound`. A suite that drives a hook with NO core behind it overrides this and calls
    /// `_bindToRentStub` — the hook refuses a share change while unbound, deliberately.
    function _deployHookFor(uint256 a) internal virtual returns (ssAMMHook fresh) {
        return _deployHookFor(a, hookTau);
    }

    /// @dev The `tau` the one-argument `_deployHookFor` mines at, `SSAMM_TAU` unless a test lowers
    /// it. A test that walks a Guarantor through a whole exit and then reads the oracle lowers it
    /// to canon's one-day floor, since the fixture gate goes stale past its three-day `tauStale`
    /// and a seven-day warp would leave every later rate read stale.
    uint256 internal hookTau = SSAMM_TAU;

    /// @dev The Issuer's whole genesis book back out as tokens, through canon's cooldown and
    /// release (D117): the state an unseeded genesis used to start in, with `W_F` in the Issuer's
    /// hands, reached the only way it now can be. Warps to the unlock time.
    function _exitGenesisBook(MetaVifi metaVifi, bytes32 id) internal {
        ssAMMHook h = ssAMMHook(address(metaVifi.currency(id).ssammKey.hooks));
        uint256 held = h.shares(issuer);
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, held);
        vm.warp(unlockAt);
        vm.prank(issuer);
        keeper.removeLiquidity(id, 0, 0);
    }

    /// @dev `bps` of the Issuer's shares back out as tokens, through the cooldown, and the tokens paid. A real
    /// Guarantor withdrawal: both legs leave pro rata, so the pool keeps its price and theta falls by that share.
    /// Warps to the unlock time.
    function _withdrawIssuerShare(MetaVifi metaVifi, bytes32 id, uint256 bps)
        internal
        returns (uint256 ftOut, uint256 fiatOut)
    {
        ssAMMHook h = ssAMMHook(address(metaVifi.currency(id).ssammKey.hooks));
        uint256 shares = h.shares(issuer) * bps / 10_000;
        vm.prank(issuer);
        uint256 unlockAt = keeper.requestRemoveLiquidity(id, shares);
        vm.warp(unlockAt);
        vm.prank(issuer);
        (ftOut, fiatOut) = keeper.removeLiquidity(id, 0, 0);
    }

    /// @dev The FT the vpAMM holds, read off balances: the PoolManager's whole FT balance less the
    /// ssAMM hook's ERC-6909 claim on the same token. Since D116 the genesis `W_F` sits in the
    /// PoolManager too, as the ssAMM's FT reserve, so the PoolManager's balance alone is no longer
    /// `Y_F`.
    function _vpammFt(MetaVifi metaVifi, bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        return c.ft.balanceOf(Addresses.POOL_MANAGER)
            - pm.balanceOf(address(c.ssammKey.hooks), uint256(uint160(address(c.ft))));
    }

    /// @dev `_deployHookFor` at a commitment lock of the caller's choosing, for the suites that
    /// test `tau` itself.
    /// @dev The hook is built for the core of the most recent `keeper`, whose factory is the only
    /// address that can open its pool. A suite with no keeper drives its hooks without a core, so
    /// the hook is built for the stand-in, which names the test as its factory.
    function _deployHookFor(uint256 a, uint256 tau) internal returns (ssAMMHook fresh) {
        address metaVifi = address(keeper) != address(0) ? address(keeper.metaVifi()) : address(_rentStub());
        return _deployHookFor(metaVifi, a, tau);
    }

    /// @dev `_deployHookFor` for a core the test names, for a suite that builds a second core.
    function _deployHookFor(address metaVifi, uint256 a, uint256 tau) internal returns (ssAMMHook fresh) {
        HookBeacon beacon = _ssammBeaconFor(metaVifi);
        (address candidate, uint256 salt) = Deploy.minessAMMHook(beacon, a, tau, hookSalt);
        hookSalt = salt + 1;
        fresh = Deploy.ssammHook(beacon, a, tau, bytes32(salt));
        assertEq(address(fresh), candidate, "the hook deployed at the mined salt");
        // Every currency needs both hooks, so the VARQ hook for the same currency is deployed now
        // and handed out by `_deployVARQHookFor()` without a call. See that function.
        if (address(keeper) != address(0)) _stashVARQHook();
    }

    /// @dev The ssAMM logic and its beacon for `core`, deployed once, at addresses the core fixes. A create from
    /// the test would move its nonce, so every address it creates afterwards, the FT's among them, and with it
    /// the pool's token order; the deploys are sent as another account for the same reason.
    function _ssammBeaconFor(address core) internal returns (HookBeacon beacon) {
        beacon = ssammBeacons[core];
        if (address(beacon) != address(0)) return beacon;
        address logic = address(
            (uint160(uint256(keccak256(abi.encode("ssamm logic", core)))) & ~uint160(Hooks.ALL_HOOK_MASK))
                | _ssammHookFlags()
        );
        vm.prank(BEACON_DEPLOYER);
        deployCodeTo("src/hooks/ssAMMHook.sol:ssAMMHook", abi.encode(core), logic);
        beacon = HookBeacon(address(uint160(uint256(keccak256(abi.encode("ssamm beacon", core))))));
        vm.prank(BEACON_DEPLOYER);
        deployCodeTo(
            "src/hooks/HookBeacon.sol:HookBeacon",
            abi.encode(core, DataTypes.UpgradeKind.ssAMMHook, _ssammHookFlags(), logic),
            address(beacon)
        );
        ssammBeacons[core] = beacon;
    }

    mapping(address core => HookBeacon) internal ssammBeacons;
    address private constant BEACON_DEPLOYER = address(uint160(uint256(keccak256("hook beacon deployer"))));

    /// @dev `_ssammBeaconFor` for the VARQ logic and its beacon.
    function _varqBeaconFor(address core) internal returns (HookBeacon beacon) {
        beacon = varqBeacons[core];
        if (address(beacon) != address(0)) return beacon;
        address logic = address(
            (uint160(uint256(keccak256(abi.encode("varq logic", core)))) & ~uint160(Hooks.ALL_HOOK_MASK))
                | Deploy.VARQ_HOOK_FLAGS
        );
        vm.prank(BEACON_DEPLOYER);
        deployCodeTo("src/hooks/VARQHook.sol:VARQHook", abi.encode(core), logic);
        beacon = HookBeacon(address(uint160(uint256(keccak256(abi.encode("varq beacon", core))))));
        vm.prank(BEACON_DEPLOYER);
        deployCodeTo(
            "src/hooks/HookBeacon.sol:HookBeacon",
            abi.encode(core, DataTypes.UpgradeKind.VARQHook, Deploy.VARQ_HOOK_FLAGS, logic),
            address(beacon)
        );
        varqBeacons[core] = beacon;
    }

    mapping(address core => HookBeacon) internal varqBeacons;

    /// @dev Deploys the next VARQ hook for the current keeper's core ahead of time, so the
    /// builder that names `_deployVARQHookFor()` after `vm.expectRevert` makes no call.
    function _stashVARQHook() internal {
        stashedVARQHook = _deployVARQHookFor(keeper.metaVifi());
        stashedFor = keeper;
    }

    /// @dev One mined VARQ proxy for one currency of `metaVifi` (D107), through `Deploy.mineVARQHook`
    /// for `_deployHookFor`'s reason. It resumes from `hookSalt` too: the two hooks search
    /// different beacons, so sharing the cursor only skips salts, never repeats a match.
    /// @dev IT LEAVES THE HOOK UNBOUND: the factory initializes its pool and binds the id. The
    /// no-argument form mines for the core of the most recent `keeper`, which is the one whose
    /// `createCurrency` the hook is about to be handed to.
    /// @dev THE NO-ARGUMENT FORM MAKES NO CALL WHEN IT CAN. Builders name it inside a
    /// `CurrencyParams` literal, often after `vm.expectRevert`, which binds to the next call or
    /// create; a deployment there would take the expectation. So `_deployHookFor` deploys the
    /// VARQ hook beside the ssAMM hook it mines, and this returns that one when it was deployed
    /// for the current keeper, deploying only when none is waiting.
    function _deployVARQHookFor() internal returns (VARQHook fresh) {
        if (address(stashedVARQHook) != address(0) && stashedFor == keeper) {
            fresh = stashedVARQHook;
            stashedVARQHook = VARQHook(address(0));
            return fresh;
        }
        return _deployVARQHookFor(keeper.metaVifi());
    }

    VARQHook internal stashedVARQHook;
    VifiKeeper internal stashedFor;

    function _deployVARQHookFor(MetaVifi metaVifi) internal returns (VARQHook fresh) {
        HookBeacon beacon = _varqBeaconFor(address(metaVifi));
        (address candidate, uint256 salt) = Deploy.mineVARQHook(beacon, hookSalt);
        hookSalt = salt + 1;
        fresh = Deploy.varqHook(beacon, bytes32(salt));
        assertEq(address(fresh), candidate, "the VARQ hook deployed at the mined salt");
    }

    /// @notice The vpAMM door of the most recent factory `_deployFactory` built.
    vpAMMHook internal vpammDoor;

    /// @dev `_ssammBeaconFor` for the vpAMM logic and its beacon.
    function _vpammBeaconFor(address core) internal returns (HookBeacon beacon) {
        beacon = vpammBeacons[core];
        if (address(beacon) != address(0)) return beacon;
        address logic = address(
            (uint160(uint256(keccak256(abi.encode("vpamm logic", core)))) & ~uint160(Hooks.ALL_HOOK_MASK))
                | Deploy.VPAMM_HOOK_FLAGS
        );
        vm.prank(BEACON_DEPLOYER);
        deployCodeTo("src/hooks/vpAMMHook.sol:vpAMMHook", abi.encode(core), logic);
        beacon = HookBeacon(address(uint160(uint256(keccak256(abi.encode("vpamm beacon", core))))));
        vm.prank(BEACON_DEPLOYER);
        deployCodeTo(
            "src/hooks/HookBeacon.sol:HookBeacon",
            abi.encode(core, DataTypes.UpgradeKind.vpAMMHook, Deploy.VPAMM_HOOK_FLAGS, logic),
            address(beacon)
        );
        vpammBeacons[core] = beacon;
    }

    mapping(address core => HookBeacon) internal vpammBeacons;

    /// @dev The production deploy order (D108): the core exists, the door is a proxy of its
    /// vpAMM beacon, and the factory takes the door. Every suite builds its factory here.
    function _deployFactory(MetaVifi metaVifi) internal returns (ViFiFactory) {
        return _deployFactory(metaVifi, address(_fixtureGate()));
    }

    function _deployFactory(MetaVifi metaVifi, address gate) internal returns (ViFiFactory) {
        vpammDoor = _deployvpAMMHookFor(metaVifi);
        return _newFactory(metaVifi, gate);
    }

    /// @dev Kept out of line so each caller stays inside the compiler's stack limit.
    function _newFactory(MetaVifi metaVifi, address gate) private returns (ViFiFactory) {
        address ssamms = address(_ssammBeaconFor(address(metaVifi)));
        address varqs = address(_varqBeaconFor(address(metaVifi)));
        // Creating the door created its beacon.
        address vpamms = address(vpammBeacons[address(metaVifi)]);
        return new ViFiFactory(metaVifi, MAX_GAMMA, address(vpammDoor), gate, ssamms, varqs, vpamms);
    }

    /// @dev One new vpAMM proxy of `metaVifi`'s beacon, through `Deploy.minevpAMMHook`, resuming from
    /// `hookSalt` for `_deployHookFor`'s reason.
    function _deployvpAMMHookFor(MetaVifi metaVifi) internal returns (vpAMMHook fresh) {
        HookBeacon beacon = _vpammBeaconFor(address(metaVifi));
        (address candidate, uint256 salt) = Deploy.minevpAMMHook(beacon, hookSalt);
        hookSalt = salt + 1;
        fresh = Deploy.vpammHook(beacon, bytes32(salt));
        assertEq(address(fresh), candidate, "the vpAMM door deployed at the mined salt");
    }

    /// @dev A core refusal as a swap through `id`'s VARQ pool surfaces it: v4 re-throws the
    /// hook's revert inside `WrappedError`, naming the hook and `beforeSwap`.
    function _viaVARQ(MetaVifi metaVifi, bytes32 id, bytes memory inner) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(metaVifi.currency(id).varqKey.hooks),
            IHooks.beforeSwap.selector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /// @dev The hook's own revert out of v4's `WrappedError`, or `reason` unchanged when it is not
    /// wrapped, for a test that decodes the revert data itself.
    function _unwrapHookRevert(bytes memory reason) internal pure returns (bytes memory inner) {
        if (reason.length < 4 || bytes4(reason) != CustomRevert.WrappedError.selector) return reason;
        bytes memory args = new bytes(reason.length - 4);
        for (uint256 i = 0; i < args.length; i++) {
            args[i] = reason[i + 4];
        }
        (,, inner,) = abi.decode(args, (address, bytes4, bytes, bytes));
    }

    /// @dev Binds a hook the test drives in ISOLATION, built for the stand-in core, to a stand-in currency.
    /// The stand-in names the test as its factory, the one address the hook admits a binding from. The hook
    /// admits its liquidity doors from its core alone (D115) and checkpoints canon's per-holder rent debt
    /// against the core's accumulator on every share change. Production binds inside `createCurrency`.
    function _bindToRentStub(ssAMMHook fresh) internal {
        fresh.bindCurrency(STUB_CURRENCY_ID);
    }

    bytes32 internal constant STUB_CURRENCY_ID = keccak256("stub currency");

    /// @dev The stand-in, placed on first use. It names the test as its factory, so the test is the
    /// one address that can open the pool of a hook built for it.
    /// @dev Placed with `vm.etch`, not `new`: a hook needs the stand-in's address before the suite's
    /// tokens exist, and a create or a call from the test here would move the test's nonce, so
    /// every address the test creates afterwards, the FT's among them, and with it the pool's
    /// token order.
    function _rentStub() internal returns (HookCoreStub) {
        if (address(rentStub) == address(0)) _placeRentStub();
        return rentStub;
    }

    /// @dev Where the stand-in is placed: an address no create from the test can reach.
    address private constant RENT_STUB_AT = address(uint160(uint256(keccak256("hook core stub"))));

    function _placeRentStub() private {
        vm.etch(RENT_STUB_AT, type(HookCoreStub).runtimeCode);
        // Slot 0 is the stand-in's `factory`.
        vm.store(RENT_STUB_AT, bytes32(0), bytes32(uint256(uint160(address(this)))));
        rentStub = HookCoreStub(RENT_STUB_AT);
    }

    /// @dev The stand-in, for hooks a fixture drives without a core behind them.
    HookCoreStub internal rentStub;

    /// @dev The five bits `BaseCustomCurve` declares (`BaseCustomCurve.sol:293-310`), restated
    /// here rather than read off `ViFiFactory.SSAMM_HOOK_FLAGS`: a fixture that asked the
    /// contract under test for the constant it is being checked against would agree with it
    /// however wrong it was.
    function _ssammHookFlags() internal pure returns (uint160) {
        return uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );
    }
}

/// @notice A stand-in core for hook fixtures that have no core at all. It answers the question
/// `ssAMMHook` asks of `MetaVifi`, and answers it honestly: a pool with no fee history has an
/// accumulator of zero, and a core with no Guardian is never paused. It takes the hook's theta sync after a swap and does nothing, because a
/// hook with no core has no breach clock. And it is the caller the hook admits (D115): `run` opens a PoolManager lock
/// and calls the hook from inside it, as `MetaVifi` does inside VifiKeeper's lock, bubbling any
/// revert unchanged.
/// @dev It pays deposits out of its own balance, so a test moves the legs onto it and has it
/// approve the hook first, the way the core approves exact legs before `addLiquidity`.
contract HookCoreStub is IUnlockCallback {
    IPoolManager internal constant POOL_MANAGER = IPoolManager(Addresses.POOL_MANAGER);

    /// @dev The address the hook admits as the initializer of its pool. Storage, not an immutable,
    /// and the first slot: the fixture places this contract's runtime code and writes the slot.
    address public factory;

    /// @dev The hook's logic and beacon read these where they are built. The stand-in's factory, the test,
    /// is also its upgrader.
    function upgrader() external view returns (address) {
        return factory;
    }

    function poolManager() external pure returns (IPoolManager) {
        return POOL_MANAGER;
    }

    function rentIndex(bytes32) external pure returns (uint256) {
        return 0;
    }

    /// @dev The pause deadlines the hook reads before a swap or a deposit. A stand-in core is never paused.
    function pausedUntil() external pure returns (uint256) {
        return 0;
    }

    function pausedUntilOf(bytes32) external pure returns (uint256) {
        return 0;
    }

    function syncTheta(bytes32) external {}

    function approve(address token, address spender, uint256 amount) external {
        IERC20(token).approve(spender, amount);
    }

    function run(address target, bytes calldata data) external returns (bytes memory) {
        return POOL_MANAGER.unlock(abi.encode(target, data));
    }

    function unlockCallback(bytes calldata payload) external returns (bytes memory) {
        require(msg.sender == address(POOL_MANAGER), "HookCoreStub: not the PoolManager");
        (address target, bytes memory data) = abi.decode(payload, (address, bytes));
        (bool ok, bytes memory ret) = target.call(data);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 0x20), mload(ret))
            }
        }
        return ret;
    }
}
