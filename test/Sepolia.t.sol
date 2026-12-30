// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MetaVifi, BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {VpammReads} from "test/utils/VpammReads.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ssAMMHook, SSAMM_MINIMUM_LIQUIDITY} from "src/hooks/ssAMMHook.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {Permit2Digest} from "script/helpers/Permit2Digest.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

interface IERC20Meta {
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
}

/// @notice The Base Sepolia rows, against the live chain. `Addresses.t.sol` is the mainnet
/// twin; this proves the 84532 rows resolve to addresses that exist and identify themselves.
/// @dev No block pin: the rented addresses are long-lived and the suite creates only new state,
/// and a pinned Sepolia block is the first thing a public endpoint refuses to serve.
contract SepoliaAddressesTest is Test {
    function setUp() public {
        vm.createSelectFork("base_sepolia");
    }

    function _eq(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }

    function test_sepolia_rowsAreLiveAndNamed() public view {
        assertEq(block.chainid, Addresses.BASE_SEPOLIA, "chain");

        assertTrue(_eq(IERC20Meta(Addresses.USDC_BASE_SEPOLIA).symbol(), "USDC"), "usdc symbol");
        assertEq(IERC20Meta(Addresses.USDC_BASE_SEPOLIA).decimals(), 6, "usdc dp");

        assertGt(Addresses.POOL_MANAGER_BASE_SEPOLIA.code.length, 0, "poolmanager code");
    }
}

/// @notice The testnet deployment end to end on a Base Sepolia fork: the real rented
/// infrastructure (the v4 PoolManager) with mocks
/// for the escrow asset, the NGN/USD feed, the fiat leg and the AYC vault.
/// @dev Every construction goes through `script/helpers/Deploy.sol`, the same library the
/// scripts call, so this is the rehearsal for `PrepareSepoliaMocks` through `ProposeCurrencyAdmission`
/// with the broadcast replaced by a fork.
contract SepoliaDeploymentTest is Test {
    /// @dev P_R and rho, restated here because this suite is plain `Test` (no `ForkFixture`) and
    /// the core no longer exposes the two ratios: the read layer owns them.
    function _pRAt(MetaVifi metaVifi, bytes32 ccy) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    function _rhoAt(MetaVifi metaVifi, bytes32 ccy) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(ccy);
        return VpammReads.rho(c.vpammKey, c.ftIsCurrency0);
    }

    uint256 internal constant RR_MAX = 1.5e18;
    uint256 internal constant PAUSE_MAX = 7 days; // canon's G-49 ceiling, and config.toml's pause_max
    uint256 internal constant DEFEND_WINDOW = 1 days; // canon's defend window, and its compiled floor
    uint256 internal constant DEFEND_CAP_BPS = 2_500;

    /// @dev The committed `[termination]` figures and the currency configs' default floor -- this suite
    /// deploys what `config.toml` deploys.
    uint256 internal constant THETA_MIN = 0.1e18;
    uint256 internal constant THETA_MIN_FLOOR = 0.01e18;
    uint256 internal constant THETA_MIN_CEILING = 0.5e18;
    uint256 internal constant GRACE_WINDOW = 7 days;
    uint256 internal constant GRACE_WINDOW_FLOOR = 1 days;
    uint256 internal constant GRACE_WINDOW_CEILING = 30 days; // canon's 25%, and its compiled ceiling
    uint256 internal constant MAX_GAMMA = 5e16; // canon's G-48 5%
    uint256 internal constant FLOAT = 500_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant TICK_SPACING = 60;
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant VENUE_DEPOSIT = 100_000e6;
    uint256 internal constant YIELD = 1_000e6;
    uint256 internal constant WITHDRAW = 100_000e6;

    MetaVifi internal meta;
    VifiKeeper internal keeper;
    ViFiFactory internal factory;
    VifiUSDC internal vifiUsdc;
    ERC4626Adapter internal adapter;
    OracleGate internal rateSource;
    MockUSDC internal usdc;
    MockFiat internal fiat;
    MockERC4626 internal vault;
    ssAMMHook internal hook;

    bytes32 internal id;
    uint256 internal oR;
    uint256 internal premium;
    GenesisMath.Genesis internal g;
    uint256 internal hookSalt;
    HookBeacon internal ssammBeacon;
    HookBeacon internal varqBeacon;
    HookBeacon internal vpammBeacon;

    address internal lp = makeAddr("lp");
    address internal issuer;
    uint256 internal issuerKey;

    function setUp() public {
        vm.createSelectFork("base_sepolia");
        (issuer, issuerKey) = makeAddrAndKey("issuer");

        // 1. Genesis, through the Deploy library the script uses. The escrow asset is the mock
        //    from `PrepareSepoliaMocks`, which is what makes the mainnet-sized provision possible.
        Deploy.checkRentedInfra();
        usdc = new MockUSDC();
        // Governance first, as `DeployVifi` does: the core takes its address as an immutable.
        // This test contract holds every role, so the wiring below needs no pranks -- the role
        // boundaries themselves are asserted in `GovernanceGates.t.sol`, not in a deploy rehearsal.
        VifiGovernance governance = Deploy.governance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: address(this),
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        meta = Deploy.metaVifi(
            RR_MAX,
            address(usdc),
            address(governance),
            PAUSE_MAX,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            Deploy.TerminationBounds({
                thetaMinFloor: THETA_MIN_FLOOR,
                thetaMinCeiling: THETA_MIN_CEILING,
                graceWindow: GRACE_WINDOW,
                graceWindowFloor: GRACE_WINDOW_FLOOR,
                graceWindowCeiling: GRACE_WINDOW_CEILING,
                pendingLossWindow: 7 days
            }),
            DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days}),
            address(this)
        );
        // The door's logic is mined with the core's address; its beacon's proxy goes to the factory (D108).
        (, uint256 doorLogicSalt) = Deploy.minevpAMMLogic(Addresses.CREATE2_PROXY, address(meta), 0);
        vpammBeacon = Deploy.vpammHookBeacon(
            address(meta), address(Deploy.vpammLogicViaProxy(address(meta), bytes32(doorLogicSalt)))
        );
        (address door, uint256 doorSalt) = Deploy.minevpAMMHook(vpammBeacon, hookSalt);
        hookSalt = doorSalt + 1;
        assertEq(address(Deploy.vpammHook(vpammBeacon, bytes32(doorSalt))), door, "the door at the mined salt");
        rateSource = Deploy.oracleGate(address(governance));
        Deploy.bindOracleGate(governance, address(rateSource));
        (, uint256 logicSalt) = Deploy.minessAMMLogic(address(this), address(meta), 0);
        ssammBeacon =
            Deploy.ssammHookBeacon(address(meta), address(Deploy.ssammLogic(address(meta), bytes32(logicSalt))));
        (, uint256 varqLogicSalt) = Deploy.mineVARQLogic(address(this), address(meta), 0);
        varqBeacon =
            Deploy.varqHookBeacon(address(meta), address(Deploy.varqLogic(address(meta), bytes32(varqLogicSalt))));
        factory = Deploy.factory(
            meta, MAX_GAMMA, door, address(rateSource), address(ssammBeacon), address(varqBeacon), address(vpammBeacon)
        );
        Deploy.bindGovernance(governance, meta);
        Deploy.bindFactory(meta, factory);
        keeper = Deploy.keeper(meta, factory);
        Deploy.bindKeeper(governance, meta, keeper);
        vifiUsdc = Deploy.vault(meta, governance, 7 days, 14 days);
        Deploy.bindVault(meta, vifiUsdc);
        Deploy.bindVaultGovernance(governance, vifiUsdc);

        // 2. The float, funded the way an LP funds it: a deposit into vifiUSDC settles
        //    straight into the core's A_U.
        usdc.mint(lp, FLOAT);
        vm.startPrank(lp);
        IERC20(address(usdc)).approve(address(vifiUsdc), FLOAT);
        vifiUsdc.deposit(FLOAT, lp);
        vm.stopPrank();

        // 3. The fiat and vault mocks, and the AYC venue over the vault one.
        fiat = new MockFiat("cNGN", "cNGN", 6);
        vault = new MockERC4626(IERC20(address(usdc)), "Mock Yield USDC", "myUSDC");
        adapter = Deploy.aycAdapter(meta, address(vault));
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );

        // 4. The currency: admitted to the chain's oracle gate, per-currency hook mined and
        //    deployed, then the registration that draws the provision.
        string memory ngnToml = vm.readFile("config/ngn.config.toml");
        Deploy.registerOracle(rateSource, Deploy.resolveZkOracle(ngnToml));
        (bytes32 ngnId, DataTypes.RateProofRequestParams memory request) = Deploy.resolveProofRequest(ngnToml);
        Deploy.bindProofRequest(rateSource, ngnId, request);
        oR = rateSource.rate(keccak256("NGN"));
        premium = oR / 20;
        g = GenesisMath.construct(PROVISION * 1e12, oR, premium, BUFFER);
        hook = _deployHookFor(SSAMM_A);
        // The Issuer's genesis stake and fiat leg, which `createCurrency` pulls inside its lock
        // (D116). On the real cNGN, minting the fiat is the step gated behind the operator's
        // whitelist.
        uint256 seedFiat = Math.ceilDiv(g.wF, 1e12);
        uint256 stake = GenesisMath.issuerUsdc(PROVISION);
        fiat.mint(issuer, seedFiat);
        usdc.mint(issuer, stake);
        vm.startPrank(issuer);
        fiat.approve(Addresses.PERMIT2, seedFiat);
        IERC20(address(usdc)).approve(Addresses.PERMIT2, stake);
        vm.stopPrank();
        ViFiFactory.CurrencyParams memory p = ViFiFactory.CurrencyParams({
            currencyName: "NGN",
            rwaFiat: address(fiat),
            rateSource: address(rateSource),
            issuer: issuer,
            provision: PROVISION,
            premium: premium,
            buffer: BUFFER,
            gamma: 0,
            thetaMin: THETA_MIN,
            alphaBps: 10_000,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(hook),
            varqHook: address(_deployVARQHook()),
            vpammFee: 0,
            vpammTickSpacing: TICK_SPACING
        });
        // The Issuer's consent to exactly this currency, signed over Permit2's typed data.
        VifiKeeper.IssuerPermit memory permit = VifiKeeper.IssuerPermit({
            usdcAmount: stake, rwaAmount: seedFiat, nonce: 0, deadline: block.timestamp, signature: ""
        });
        ISignatureTransfer.TokenPermissions[] memory permitted = new ISignatureTransfer.TokenPermissions[](2);
        permitted[0] = ISignatureTransfer.TokenPermissions({token: address(usdc), amount: stake});
        permitted[1] = ISignatureTransfer.TokenPermissions({token: address(fiat), amount: seedFiat});
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(
            issuerKey,
            Permit2Digest.seedDigest(
                block.chainid, Addresses.PERMIT2, address(keeper), p, oR, permitted, permit.nonce, permit.deadline
            )
        );
        permit.signature = abi.encodePacked(r, s, v);
        id = keeper.createCurrency(p, permit);
    }

    /// @dev The currency's VARQ hook (D107), one mined proxy of the VARQ beacon.
    function _deployVARQHook() internal returns (VARQHook fresh) {
        (address candidate, uint256 salt) = Deploy.mineVARQHook(varqBeacon, hookSalt);
        hookSalt = salt + 1;
        fresh = Deploy.varqHook(varqBeacon, bytes32(salt));
        assertEq(address(fresh), candidate, "the VARQ hook deployed at the mined salt");
    }

    /// @dev One mined proxy of the ssAMM beacon per currency.
    function _deployHookFor(uint256 a) internal returns (ssAMMHook fresh) {
        (address candidate, uint256 salt) = Deploy.minessAMMHook(ssammBeacon, a, 7 days, hookSalt);
        hookSalt = salt + 1;
        fresh = Deploy.ssammHook(ssammBeacon, a, 7 days, bytes32(salt));
        assertEq(address(fresh), candidate, "the hook deployed at the mined salt");
    }

    function test_sepolia_genesis_registersPricesAndBooks() public view {
        assertEq(meta.currency(id).provision, PROVISION, "provision recorded");
        assertEq(meta.currency(id).genesisOr, oR, "genesis O_R recorded");
        assertGt(meta.navLP(id), 0, "vpAMM position held by the core");
        assertEq(meta.maxDraw(), FLOAT - PROVISION + GenesisMath.issuerUsdc(PROVISION), "the vault leg left the float");

        // The books Definition 10 says genesis produces, to the unit: P0's mint leg plus the
        // float leg plus P6, so `S_U = E_U = Delta`, `H_U = 0` and `C_U = zeta*Delta`.
        assertEq(meta.currency(id).sU, PROVISION, "sU is the whole provision");
        assertEq(meta.currency(id).hU, 0, "H_U is empty: P6 moved the buffer into C_U");
        assertEq(_cU(meta, id), g.cU / 1e12, "C_U is the genesis buffer");

        // Genesis enters equilibrium: P_R = O_R exactly, and the pool opens at the parallel price.
        assertApproxEqAbs(_pRAt(meta, id), oR, 1, "P_R == O_R at genesis");
        assertApproxEqRel(_rhoAt(meta, id), premium, 1e12, "rho == I_R at genesis");
        assertGt(meta.navL(), 0, "the L-book is valued");
    }

    /// @dev The genesis seed ran inside `createCurrency` (D116), paying the Issuer's whole fiat leg.
    function test_sepolia_stableLeg_seedsFromTheIssuer() public view {
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(fiat.balanceOf(issuer), 0, "the Issuer's whole fiat leg went in");
        assertEq(c.ft.balanceOf(issuer), 0, "and it holds shares, not loose W_F");

        assertGt(hook.totalShares(), 0, "S_G > 0 from birth");
        assertEq(hook.shares(address(0)), SSAMM_MINIMUM_LIQUIDITY, "the locked minimum is reserved");
        assertEq(
            hook.shares(issuer) + hook.shares(address(0)),
            hook.totalShares(),
            "the Issuer holds everything but the locked minimum"
        );
    }

    function test_sepolia_currencyConfig_parsesAndIsFeasible() public view {
        string memory toml = vm.readFile("config/ngn.config.toml");
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, block.chainid, address(rateSource), address(hook), address(0));
        // The chain table names the live `PrepareSepoliaMocks` pair, not this fixture's fresh mocks.
        assertEq(IERC20Meta(p.rwaFiat).decimals(), 6, "rwa is live and 6 dp");
        assertEq(p.provision, PROVISION, "provision is the mainnet figure");
        assertEq(p.buffer, BUFFER, "zeta");
        assertEq(p.ssammA, SSAMM_A, "A");
        assertTrue(p.issuer != address(0), "the Issuer is set");
        uint256 genesisRate = vm.parseUint(vm.parseTomlString(toml, ".zk_oracle.genesis_rate"));
        assertEq(p.premium, genesisRate / 20, "premium is 5% of the configured genesis rate");
        // GenesisMath reverts `GenesisMath__Infeasible` past (2/3)*O_R at this zeta, so the construction IS
        // the feasibility check `prepare-currency-simulate` performs before a broadcast.
        GenesisMath.construct(p.provision * 1e12, genesisRate, p.premium, p.buffer);
    }

    function test_sepolia_aycVenue_depositEarnsAndPaysOut() public {
        uint256 cUBefore = _cU(meta, id);

        // 1. The core deploys idle USDC into the vault through the adapter.
        meta.deployIdle(meta.adapters(0), VENUE_DEPOSIT);
        assertEq(adapter.principal(), VENUE_DEPOSIT, "the basis is the dollars in");
        assertGt(vault.balanceOf(address(adapter)), 0, "the vault holds the position");
        assertEq(aycValueOf(meta), VENUE_DEPOSIT, "marked at basis");

        // 2. Yield arrives as a donation: the mock vault has no strategy.
        uint256 vaultBal = IERC20(address(usdc)).balanceOf(address(vault));
        deal(address(usdc), address(vault), vaultBal + YIELD, true);

        // 3. The mark recognizes it, `∝ E_U` across the live registry, into the purse, no faster than the venue's gain
        //    rate allows: one week's allowance, and the rest of the yield waits for later marks. The one wei of
        //    slack is the vault's `previewRedeem` floor, not a split error.
        vm.warp(vm.getBlockTimestamp() + 7 days);
        uint256 allowance = Math.mulDiv(VENUE_DEPOSIT, TEST_GAIN_RATE_BPS * 7 days, 10_000 * 365 days);
        assertLt(allowance, YIELD, "not vacuous: the yield is larger than one week's allowance");
        uint256 gain = keeper.markYield();
        assertApproxEqAbs(gain, allowance, 1, "the gain is recognized to the allowance");
        assertEq(_cU(meta, id) - cUBefore, gain, "and lands in C_U in full");

        // 4. Deploy the rest of the idle balance above the buffer floor, so a withdrawal MUST come out of the
        //    venue for everything past the floor.
        uint256 kept = meta.navL() / BUFFER_FLOOR_DIVISOR;
        meta.deployIdle(meta.adapters(0), IERC20(address(usdc)).balanceOf(address(meta)) - kept);

        // 5. The LP exits, and the exit is ASYNCHRONOUS now: request, wait out the cooldown,
        // fulfil, then claim. The rented strategy's synchronous `withdraw` is what vifiUSDC
        // deliberately replaced, so there is no one-call form of this leg to assert any more.
        uint256 lpBefore = IERC20(address(usdc)).balanceOf(lp);
        uint256 venueBefore = IERC20(address(usdc)).balanceOf(address(vault));
        uint256 basisBefore = adapter.principal();
        uint256 sharesBefore = vault.balanceOf(address(adapter));

        uint256 exiting = vifiUsdc.convertToShares(WITHDRAW);
        vm.prank(lp);
        vifiUsdc.requestRedeem(exiting, lp, lp);

        (, uint64 eligible,,,,) = vifiUsdc.epochAt(vifiUsdc.settlementEpochIndex());
        vm.warp(eligible);
        vifiUsdc.fulfillEpoch();

        uint256 claimable = vifiUsdc.maxRedeem(lp);
        vm.prank(lp);
        uint256 paid = vifiUsdc.redeem(claimable, lp, lp);

        assertEq(IERC20(address(usdc)).balanceOf(lp) - lpBefore, paid, "the LP was paid what it claimed");
        // The epoch's own mark books more of the deferred yield, so the shares exit at a price above the quote taken
        // at the request, by no more than the yield still unbooked
        assertGe(paid, WITHDRAW - 1, "and that is at least the amount it asked to exit");
        assertLe(paid, WITHDRAW + (YIELD - gain), "and no more than the yield still unbooked adds");
        assertEq(
            venueBefore - IERC20(address(usdc)).balanceOf(address(vault)),
            paid - kept,
            "the venue paid what idle lacked"
        );
        assertApproxEqAbs(
            adapter.principal(),
            Math.mulDiv(basisBefore, vault.balanceOf(address(adapter)), sharesBefore),
            2,
            "basis follows the remaining vault shares"
        );
    }

    /// @dev C_U = S_U - S_R, USDC 6 dp. The core no longer exposes `cU(id)`; the read layer owns
    /// it, so this standalone suite restates the identity. `ForkFixture` carries the same helper
    /// for the fork suites.
    function _cU(MetaVifi metaVifi, bytes32 id_) internal view returns (uint256) {
        DataTypes.Currency memory c = metaVifi.currency(id_);
        uint256 sR = c.rt.totalSupply() / 1e12;
        if (c.sU < sR) revert Errors.Core__HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }
}
