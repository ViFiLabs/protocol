// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {StdConstants} from "@forge-std/StdConstants.sol";
import {stdToml} from "@forge-std/StdToml.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {BeaconProxy} from "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {SusdsAdapter, SUSDS_MAX_PREMIUM_BPS} from "src/ayc/SusdsAdapter.sol";
import {IPSM3} from "@spark/interfaces/IPSM3.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ssAMMHook, SSAMM_MIN_COMMITMENT_LOCK, SSAMM_MAX_COMMITMENT_LOCK} from "src/hooks/ssAMMHook.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";
import {vpAMMHook} from "src/hooks/vpAMMHook.sol";
import {HookBeacon} from "src/hooks/HookBeacon.sol";
import {IHookBeacon} from "src/interfaces/IHookBeacon.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {IHookLogic} from "src/interfaces/IHookLogic.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {
    AycLib,
    AYC_GAIN_RATE_MAX_BPS,
    AYC_GAIN_RATE_MIN_BPS,
    AYC_MAX_AGE_MAX,
    AYC_MAX_AGE_MIN
} from "src/lib/AycLib.sol";
import {
    AYC_READ_GAS_MAX,
    AYC_READ_GAS_MIN,
    AYC_WRITE_GAS_MAX,
    AYC_WRITE_GAS_MIN
} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {IRent} from "src/interfaces/core/IRent.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {GuarantorLib} from "src/lib/GuarantorLib.sol";
import {MintLib} from "src/lib/MintLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {TerminationLib} from "src/lib/TerminationLib.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {DEPTH_NAV_CAP_BPS, DEPTH_FEE_FLOOR_MULTIPLE, DEPTH_FEE_FLOOR_LEGS} from "src/interfaces/core/IDepth.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

import {OracleGate} from "src/oracle/OracleGate.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {ORACLE_ACTIVATION_DELAY, ORACLE_RATE_CEILING, ORACLE_RATE_FLOOR} from "src/oracle/OracleGateStorage.sol";
import {ORACLE_MIN_SOURCE_AGE, ORACLE_TAU_STALE_MAX} from "src/oracle/OracleZkStorage.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {Permit2Digest} from "script/helpers/Permit2Digest.sol";
import {SignatureChecker} from "@openzeppelin/contracts/utils/cryptography/SignatureChecker.sol";

/// @notice Shared deploy library: configuration resolution, construction, and the
/// pre-broadcast guards for every ViFi deployable, one section per concern.
/// @dev The v4-periphery `test/shared/Deploy.sol` shape — a plain library with no forge
/// context of its own — homed in `script/helpers/` per AGENTS section 7. Deploy scripts and
/// the test suite import the same functions, so a test exercises exactly what a script runs
/// without ever calling a script entry point. Configuration readers take raw file contents
/// as strings; the `.s.sol` shells own the file reads and the broadcast.
/// @dev WHAT THE `require`S IN HERE ARE AND ARE NOT. Every one of them guards a FREE input:
/// a value an operator supplies (TOML, `--account`, `--chain-id`, `--libraries`) that no
/// constructor already rejects. There is deliberately no post-deploy readback of a
/// constructor-set immutable — that assertion cannot fire and would read as a threat model
/// nobody holds (section 7). Reasons are short bare labels, distinct from the `Scope__Error`
/// convention `src/` uses.
library Deploy {
    using stdToml for string;

    /// @notice What one network rents for the protocol itself: every chain-varying address a
    /// deploy binds, zero where the network has none. Read through `networkConfig`. What a
    /// CURRENCY pairs against per chain is not here; it is keyed by chain id in that currency's
    /// own TOML (`resolveCurrency`).
    struct NetworkConfig {
        address usdc;
        address poolManager;
        address aycVenue;
    }

    /// @notice One currency's gate seed, from its `[zk_oracle]` table. The proof request is separate.
    struct ZkOracleParams {
        bytes32 currencyId;
        uint256 genesisRate;
        DataTypes.OracleGuardParams guard;
    }

    /// @notice Everything `genesis` needs, resolved from `config.toml` and the network before the
    /// broadcast. Held in memory as one struct so an optimizer-off coverage build stays within
    /// stack depth.
    struct GenesisParams {
        address usdc;
        uint256 rrMax;
        VifiGovernance.Appointment appointment;
        // Zero for every script run: no delay is read from config. The Owner sets the Curator's delay on the
        // role after genesis. A suite sets it to exercise a deployment that starts delayed.
        VifiGovernance.Delays delays;
        uint32 executionWindow;
        uint256 pauseMax;
        uint256 defendWindow;
        uint256 defendCapBps;
        uint256 maxGamma;
        TerminationBounds termination;
        DataTypes.RampParams ramp;
        // The upgrade timelock's minimum delay, in seconds.
        uint256 upgradeDelay;
        uint64 cooldown;
        uint64 epochLength;
        uint16 entryBps;
        uint16 exitBps;
        uint16 mgmtBps;
        uint16 perfBps;
    }

    /// @notice What `genesis` deployed and bound.
    struct Genesis {
        VifiGovernance governance;
        MetaVifi metaVifi; // the proxy
        TimelockController upgradeTimelock;
        address door;
        HookBeacon ssammBeacon; // the ssAMM hooks' beacon, holding their first logic
        HookBeacon varqBeacon; // the VARQ hooks' beacon, holding their first logic
        HookBeacon vpammBeacon; // the vpAMM door's beacon, holding its first logic
        ViFiFactory factory;
        VifiKeeper keeper;
        VifiUSDC vault;
        OracleGate oracleGate;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The five permission bits a `BaseCustomCurve` hook must encode in its own
    /// address, restated for the mine.
    /// @dev A RESTATEMENT, NOT A READ, because `ViFiFactory.SSAMM_HOOK_FLAGS` is `internal`
    /// and because a miner that asked the contract it must satisfy for the answer would
    /// agree with it however wrong it was. If this drifts from the factory's set, nothing is
    /// silent: `BaseHook`'s constructor validates the deployed address against
    /// `getHookPermissions` and reverts `HookAddressNotValid`, so a wrong value here fails
    /// at the `new`, on the first hook the suite or a script deploys.
    uint160 internal constant SSAMM_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    /// @notice The five permission bits `vpAMMHook` declares, restated for the mine for the same
    /// reason as `SSAMM_HOOK_FLAGS`.
    uint160 internal constant VPAMM_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_DONATE_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    /// @notice The four permission bits `VARQHook` declares, restated for the mine for the same
    /// reason as `SSAMM_HOOK_FLAGS`.
    uint160 internal constant VARQ_HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    /// @dev Iterations one hook mine may spend before giving up. Forty times the 2^14 expected
    /// cost of a single match, so an honest mine does not reach it and a search that has
    /// genuinely gone wrong still terminates. Ten times was measured too tight: a hook's
    /// bytecode carries the metadata hash of every source it imports, so a change to `MetaVifi`
    /// moves every mined address, and one honest search in `vpAMMHook.t.sol` then needed about
    /// eleven times the expected cost.
    uint256 internal constant HOOK_MINE_LIMIT = 655_360;

    /// @dev The shortest upgrade timelock delay a mainnet deploy accepts.
    uint256 internal constant MIN_MAINNET_UPGRADE_DELAY = 7 days;

    /// @dev One USDC, 6 dp. A venue whose share unit is worth at most one raw USDC mints at least this
    /// many share units for it.
    uint256 internal constant AYC_PAR_PROBE = 1e6;

    /// @dev The two figures `SusdsAdapter` builds its minimum out of: the bps denominator, and the sUSDS wei that
    /// one raw USDC unit buys at par (6 dp USDC against 18 dp sUSDS).
    uint256 internal constant SUSDS_BPS = 10_000;
    uint256 internal constant SUSDS_WEI_PER_USDC_UNIT = 1e12;

    /// @dev The allowance an sUSDS adapter's PSM3 approvals stay above however much it has spent: half the maximum.
    uint256 internal constant SUSDS_ALLOWANCE_FLOOR = type(uint256).max / 2;

    /// @dev What the Base Sepolia deployer holds in mock USDC after step 0, in three parts, 6 dp. The float:
    /// 580,000, the least that admits the four shipped currencies, which draw 571,500 from it
    /// (90% of 635,000), after the vault's entry fee and the core's 1% buffer floor. The Issuers' stakes:
    /// 63,500, the other 10% of the four provisions. The PoolManager's USDC: 1,000,000, so a swap that takes
    /// its USDC input out of the PoolManager has balance to take. All three reach their holders by plain
    /// transfer; no later step mints.
    uint256 internal constant SEPOLIA_FLOAT_USDC = 580_000e6;
    uint256 internal constant SEPOLIA_ISSUER_STAKES_USDC = 63_500e6;
    uint256 internal constant SEPOLIA_POOL_MANAGER_USDC = 1_000_000e6;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Configuration                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canon's `RR^max` (`core-maths.md:419`), WAD. A Curator parameter inside
    /// deploy-time bounds (Definition 6), which is exactly AGENTS section 8's test for
    /// config: ViFi decides it and an operator may retune it per deployment without a code
    /// change. Not guarded here — `MetaVifi`'s constructor reverts `Core__RrMaxBelowPar(rrMax_)`
    /// on anything under par, including the `0` a missing key parses to, and forge runs that
    /// constructor in simulation before it broadcasts anything. A `require` here would be
    /// the same check one frame earlier with a worse message.
    function resolveRrMax(string memory toml) internal pure returns (uint256) {
        return _tolerantUint(toml, ".core.rr_max");
    }

    /// @dev The admission row's `maxGainBps`, the plausibility ceiling on a venue's reported
    /// gain over its cost basis, bps. A ViFi decision an operator retunes per deployment and per
    /// venue without a code change — section 8's second bucket — and the suite's figure is
    /// 2_000 (20%). Zero disables gain recognition. Above 10_000 the ceiling would admit a
    /// position worth more than twice its basis. Since `_grossValueUSD` is balance-fed
    /// (anyone may send the adapter vault shares), this ceiling bounds a donation inflating
    /// the mark. The parser refuses that upper range before the first transaction; the
    /// core checks it again at admission.
    function resolveMaxGainBps(string memory toml) internal pure returns (uint256 maxGainBps) {
        maxGainBps = _tolerantUint(toml, ".ayc.max_gain_bps");
        require(maxGainBps <= 10_000, "max_gain_bps");
    }

    /// @dev The venue's gain rate, bps of its base a year, fixed at listing inside the compiled range. It bounds how
    /// fast one mark books the venue's gain. A venue's own listing row (`resolveListingValue`) wins over
    /// `[ayc].max_gain_rate_bps`. The parser refuses a value outside the range before the first transaction; the
    /// core checks it again at admission.
    function resolveMaxGainRateBps(string memory toml, uint256 chainId, address venue)
        internal
        view
        returns (uint256 rateBps)
    {
        rateBps = resolveListingValue(toml, chainId, venue, "max_gain_rate_bps");
        require(rateBps >= AYC_GAIN_RATE_MIN_BPS && rateBps <= AYC_GAIN_RATE_MAX_BPS, "max_gain_rate_bps");
    }

    /// @dev Maximum price age in seconds, fixed at listing inside the compiled 1 to 30 day range. A venue's own
    /// listing row (`resolveListingValue`) wins over `[ayc].max_age`.
    function resolveMaxAge(string memory toml, uint256 chainId, address venue) internal view returns (uint256 maxAge) {
        maxAge = resolveListingValue(toml, chainId, venue, "max_age");
        require(maxAge >= AYC_MAX_AGE_MIN && maxAge <= AYC_MAX_AGE_MAX, "max_age");
    }

    /// @dev The freeze window in seconds, fixed at listing. A venue's own listing row wins over
    /// `[ayc].freeze_window`. The core refuses a value outside its range at listing, by name, so the range is
    /// not guarded here.
    function resolveFreezeWindow(string memory toml, uint256 chainId, address venue) internal view returns (uint256) {
        return resolveListingValue(toml, chainId, venue, "freeze_window");
    }

    /// @dev One listing value for `venue`: the key `name` of its row `[ayc.listing.<chainId>.<venue>]` (the venue
    /// address in lowercase hex, the contract the adapter wraps) when the row has it, else the same key of the
    /// shared `[ayc]` table. A venue whose price can go stale without a loss, such as sUSDS, lists with its own
    /// age and freeze window instead of the lending venue's. Only `max_age`, `freeze_window` and `max_gain_rate_bps`
    /// are read this way.
    function resolveListingValue(string memory toml, uint256 chainId, address venue, string memory name)
        internal
        view
        returns (uint256)
    {
        string memory key = _venueKey(".ayc.listing.", chainId, venue, name);
        if (StdConstants.VM.keyExistsToml(toml, key)) return _tolerantUint(toml, key);
        return _tolerantUint(toml, string.concat(".ayc.", name));
    }

    /// @dev The read gas cap the core forwards to each read of `venue`, gas, from that venue's row
    /// `[ayc.gas.<chainId>.<venue>]` (the venue address in lowercase hex), inside the compiled range. The row
    /// sets each venue's own cap at about twice the heaviest read the venue was measured to make. A venue that
    /// outgrows it reads as silent until the Curator raises it with `stepAdapterCap`. A venue with no row is
    /// refused by name: nothing downstream knows what cap it should have.
    function resolveReadGas(string memory toml, uint256 chainId, address venue)
        internal
        view
        returns (uint256 readGas)
    {
        string memory key = _venueKey(".ayc.gas.", chainId, venue, "read_gas");
        require(StdConstants.VM.keyExistsToml(toml, key), "read_gas: no row for this venue");
        readGas = _tolerantUint(toml, key);
        require(readGas >= AYC_READ_GAS_MIN && readGas <= AYC_READ_GAS_MAX, "read_gas");
    }

    /// @dev The gas cap the core forwards to `venue`'s exact withdrawal, gas, from the same row, inside the
    /// compiled range. About twice the heaviest withdrawal measured for the venue, small, near-full and full
    /// pulls all counted.
    function resolveWriteGas(string memory toml, uint256 chainId, address venue)
        internal
        view
        returns (uint256 writeGas)
    {
        string memory key = _venueKey(".ayc.gas.", chainId, venue, "write_gas");
        require(StdConstants.VM.keyExistsToml(toml, key), "write_gas: no row for this venue");
        writeGas = _tolerantUint(toml, key);
        require(writeGas >= AYC_WRITE_GAS_MIN && writeGas <= AYC_WRITE_GAS_MAX, "write_gas");
    }

    function _venueKey(string memory table, uint256 chainId, address venue, string memory name)
        private
        pure
        returns (string memory)
    {
        return string.concat(
            table,
            StdConstants.VM.toString(chainId),
            ".",
            StdConstants.VM.toLowercase(StdConstants.VM.toString(venue)),
            ".",
            name
        );
    }

    /// @dev Principal exposure cap is USDC6. Zero admits a venue with deposits disabled. The
    /// freeze window is seconds. The core refuses a window below `MIN_FREEZE_WINDOW` (`AYC__FreezeWindowBelowFloor`) or above `pause_max`
    /// (`AYC__FreezeWindowOutOfRange`) at listing, by name, so it is not guarded here.
    /// The maximum age, the freeze window and the gain rate are the venue's own listing row when it has one, see
    /// `resolveListingValue`. The gas caps are the venue's own row, see `resolveReadGas`.
    function resolveAdmissionParams(string memory toml, uint256 chainId, address venue)
        internal
        view
        returns (DataTypes.AdmissionParams memory)
    {
        return DataTypes.AdmissionParams(
            _tolerantUint(toml, ".ayc.exposure_cap"),
            resolveMaxGainBps(toml),
            resolveMaxGainRateBps(toml, chainId, venue),
            resolveMaxAge(toml, chainId, venue),
            resolveFreezeWindow(toml, chainId, venue),
            resolveReadGas(toml, chainId, venue),
            resolveWriteGas(toml, chainId, venue)
        );
    }

    /// @dev `SusdsAdapter.maxPremiumBps`, how far above par sUSDS may be priced before a
    /// deploy into that venue refuses, bps. Section 8's second bucket for `max_gain_bps`'s
    /// reason: a ViFi risk decision an operator retunes per deployment, with the immutable
    /// outer range left in Solidity as `SUSDS_MAX_PREMIUM_BPS` — canon's "inside the
    /// deploy-time ranges" split (`core-maths.md:427`, the G-48 pattern).
    /// @dev GUARDED HERE BECAUSE ONE END DOES NOT REVERT AND THE OTHER REVERTS TOO LATE. A zero
    /// bound is accepted by `SusdsAdapter`'s constructor — the floor then sits at par, which no
    /// honest rate can clear, so every deploy into the venue refuses and the failure would
    /// surface on the first `deployIdle` rather than at the deploy that caused it. A missing key is
    /// refused by the same label as a zero one. The upper end DOES revert in the constructor
    /// (`SusdsAdapter__PremiumBoundTooLoose`), but reading it off config first keeps the two ends refused in
    /// one place and names the key in the failure. `susdsAdapter` also refuses a bound the live
    /// rate has already passed.
    function resolveSusdsMaxPremiumBps(string memory toml) internal view returns (uint256 bps) {
        require(StdConstants.VM.keyExistsToml(toml, ".ayc.susds_max_premium_bps"), "susds_max_premium_bps");
        bps = _tolerantUint(toml, ".ayc.susds_max_premium_bps");
        require(bps != 0 && bps <= SUSDS_MAX_PREMIUM_BPS, "susds_max_premium_bps");
    }

    /// @dev `[governance.<chainId>]`: the five role holders `sweepRoles` hands the table to at the
    /// end of genesis. Keyed by chain because the holders are contracts deployed per chain: a Safe on
    /// Base Sepolia has no code on Base. A chain with no table is refused by name.
    /// @dev ZERO IS REFUSED HERE BECAUSE NOTHING DOWNSTREAM SEES IT. `VifiGovernance` is constructed
    /// with the deploy key in every seat (`soloAppointment`), so its `Governance__ZeroAppointment` refusal never
    /// reads these; the sweep would grant a role to the zero address and strand it.
    /// @dev A chain whose Safes are not created yet keeps the zero address in its table as the placeholder,
    /// and a holder key left out is refused by name too. Either way the deploy stops before it broadcasts.
    function resolveGovernance(string memory toml, uint256 chainId)
        internal
        view
        returns (VifiGovernance.Appointment memory a)
    {
        string memory table = string.concat(".governance.", StdConstants.VM.toString(chainId));
        require(StdConstants.VM.keyExistsToml(toml, table), "governance: no table for this chain");
        a.admin = _holder(toml, table, "admin");
        a.owner = _holder(toml, table, "owner");
        a.curator = _holder(toml, table, "curator");
        a.allocator = _holder(toml, table, "allocator");
        a.guardian = _holder(toml, table, "guardian");
        require(
            a.admin != address(0) && a.owner != address(0) && a.curator != address(0) && a.allocator != address(0)
                && a.guardian != address(0),
            "governance: zero holder"
        );
    }

    function _holder(string memory toml, string memory table, string memory role) private view returns (address) {
        string memory key = string.concat(table, ".", role);
        require(StdConstants.VM.keyExistsToml(toml, key), string.concat("governance: no ", role, " for this chain"));
        return toml.readAddress(key);
    }

    /// @dev The Admin and the Owner act with no execution delay and the Guardian cannot cancel them, and
    /// the Guardian runs every core upgrade. All three are expected to be timelock or multisig contracts.
    /// A key there is refused before the broadcast; the Curator and Allocator may be held by keys.
    function checkGovernanceCode(VifiGovernance.Appointment memory a) internal view {
        require(_isContract(a.admin), "governance admin");
        require(_isContract(a.owner), "governance owner");
        require(_isContract(a.guardian), "governance guardian");
    }

    /// @dev A key with an EIP-7702 delegation holds 23 bytes of code that start with 0xef0100. It is still a key.
    function _isContract(address account) private view returns (bool) {
        bytes memory code = account.code;
        return code.length != 0 && !(code.length == 23 && bytes3(code) == 0xef0100);
    }

    /// @dev The deploy key must leave every seat when genesis closes.
    function checkDeployerIsNotHolder(VifiGovernance.Appointment memory a, address deployer) internal pure {
        require(a.admin != deployer, "deployer is admin");
        require(a.owner != deployer, "deployer is owner");
        require(a.curator != deployer, "deployer is curator");
        require(a.allocator != deployer, "deployer is allocator");
        require(a.guardian != deployer, "deployer is guardian");
    }

    /// @dev Canon's execution window, `expiration()`. Not guarded here: the constructor
    /// refuses both zero and anything past its compiled 7-day ceiling by name
    /// (`Governance__ExpirationOutOfRange`), and forge runs that constructor in simulation before it
    /// broadcasts. The same reasoning as `rr_max`.
    function resolveExecutionWindow(string memory toml) internal pure returns (uint32) {
        return SafeCast.toUint32(_tolerantUint(toml, ".governance.windows.admission_execution"));
    }

    /// @dev The Allocator defend window, seconds. `MetaVifi`'s constructor refuses anything
    /// below the compiled floor by name (`Core__DefendWindowTooShort`), which catches the zero a
    /// missing key parses to, so this reads and does not guard.
    function resolveDefendWindow(string memory toml) internal pure returns (uint256) {
        return _tolerantUint(toml, ".governance.windows.defend_window");
    }

    /// @dev Canon's Allocator defend cap, bps: the share of `E_U` the Allocator may spend per
    /// window on its own authority. `MetaVifi`'s constructor refuses zero — what a missing or
    /// misspelled key parses to, and which would freeze the defend entirely — and anything past
    /// the compiled `ALLOCATOR_DEFEND_CAP_BPS` by name (`Core__DefendCapBpsOutOfRange`).
    /// @dev NOT GUARDED HERE, WHICH IS THE `max_gamma` SPLIT AND NOT AN OMISSION. This library's
    /// header admits a `require` only for a free input NO constructor already rejects; both ends
    /// of this one are rejected by name one frame later, and forge runs that constructor in
    /// simulation before it broadcasts anything. A guard here would be the same check with a
    /// worse message, which is the shape `resolveRrMax` and `resolveMaxGamma` already decline.
    function resolveDefendCapBps(string memory toml) internal pure returns (uint256) {
        return _tolerantUint(toml, ".governance.caps.defend_cap_bps");
    }

    /// @dev Canon's `gamma_max` (G-48), WAD. `ViFiFactory`'s constructor refuses zero and
    /// anything past the compiled `MAX_GAMMA` by name (`Factory__FeeCeilingOutOfRange`).
    /// @notice `[termination]`'s protocol-level settings: the cure window, and the ranges a
    /// deployment's theta floors and cure window must sit inside.
    /// @dev IT IS A STRUCT BECAUSE THEY ARE ONE BLOCK AND ONE ARGUMENT LIST. Five loose `uint256`s
    /// through two call layers is five chances to transpose a floor and a ceiling, and the compiler
    /// cannot tell them apart -- they are the same type. Named fields make a swap a build error at
    /// the literal instead of a bound nobody notices until a currency is refused.
    /// @dev `theta_min` ITSELF IS NOT HERE. It is per-VFE and lives in the currency's own file
    /// beside `gamma`: it is the currency's first floor, a fraction of its genesis invariant, which
    /// the Curator can later move inside this band with `setThetaMin`.
    /// @dev `pendingLossWindow` JOINS THEM BECAUSE IT TRAVELS THE SAME WAY, into the one struct the core's
    /// constructor takes, though its key sits in `[governance.windows]`: it bounds how long a loss may stay
    /// pending before the forced termination closes currencies.
    struct TerminationBounds {
        uint256 thetaMinFloor;
        uint256 thetaMinCeiling;
        uint256 graceWindow;
        uint256 graceWindowFloor;
        uint256 graceWindowCeiling;
        uint256 pendingLossWindow;
    }

    /// @notice Reads that block: the band a theta floor must sit inside, the grace window, and the
    /// pending-loss window.
    /// @dev Unguarded here for `resolveMaxGamma`'s reason: `MetaVifi`'s constructor refuses a
    /// non-range and a window outside it by name, and forge runs that constructor in simulation
    /// before broadcasting.
    function resolveTermination(string memory toml) internal pure returns (TerminationBounds memory b) {
        b.thetaMinFloor = _tolerantUint(toml, ".termination.theta_min_floor");
        b.thetaMinCeiling = _tolerantUint(toml, ".termination.theta_min_ceiling");
        b.graceWindow = _tolerantUint(toml, ".termination.grace_window");
        b.graceWindowFloor = _tolerantUint(toml, ".termination.grace_window_floor");
        b.graceWindowCeiling = _tolerantUint(toml, ".termination.grace_window_ceiling");
        b.pendingLossWindow = resolvePendingLossWindow(toml);
    }

    /// @dev How long a loss above one raw USDC unit may stay unbooked before the raise closes currencies
    /// to book it, seconds. A missing key reverts the read, and `MetaVifi`'s constructor refuses zero and
    /// anything outside its compiled range by name (`Core__PendingLossWindowOutOfRange`), so this reads
    /// and does not guard, the `pause_max` split again.
    function resolvePendingLossWindow(string memory toml) internal pure returns (uint256) {
        return _tolerantUint(toml, ".governance.windows.pending_loss_window");
    }

    /// @dev `[ayc.ramp]`, the exposure-cap ramp. Unguarded here for `resolveMaxGamma`'s reason:
    /// `MetaVifi.initialize` refuses zero and anything outside the compiled ramp by name
    /// (`AYC__RampOutOfRange`).
    function resolveRamp(string memory toml) internal pure returns (DataTypes.RampParams memory r) {
        r.initialBps = _tolerantUint(toml, ".ayc.ramp.initial_bps");
        r.stepBps = _tolerantUint(toml, ".ayc.ramp.step_bps");
        r.ceilingBps = _tolerantUint(toml, ".ayc.ramp.ceiling_bps");
        r.window = _tolerantUint(toml, ".ayc.ramp.window");
    }

    function resolveMaxGamma(string memory toml) internal pure returns (uint256) {
        return _tolerantUint(toml, ".fees.max_gamma");
    }

    /// @dev The delay of the upgrade timelock, seconds
    function resolveUpgradeDelay(string memory toml, uint256 chainId) internal pure returns (uint256 delay) {
        delay = _tolerantUint(toml, string.concat(".upgrade.", StdConstants.VM.toString(chainId), ".delay"));
        // A mainnet upgrade always leaves at least a week between the queue and the run.
        require(chainId != Addresses.BASE || delay >= MIN_MAINNET_UPGRADE_DELAY, "upgradeDelay");
    }

    /// @dev The Guardian pause ceiling, seconds. `MetaVifi`'s constructor refuses zero — what a
    /// missing key parses to — and anything past the compiled `MAX_PAUSE_DURATION` by name
    /// (`Core__PauseMaxOutOfRange`), so this reads and does not guard, the `rr_max` split again.
    function resolvePauseMax(string memory toml) internal pure returns (uint256) {
        return _tolerantUint(toml, ".governance.windows.pause_max");
    }

    /// @notice The registration parameters on `chainId` of whichever VFE `toml` describes, plus
    /// the two addresses a deploy produces rather than reads.
    /// @dev CURRENCY-AGNOSTIC: every currency file shares one schema (`[currency]` and its
    /// subtables), so one resolver serves NGN and any sibling `config/<xxx>.config.toml`.
    /// @dev `rateSource` is a registered OracleGate, and `ssammHook` and `varqHook` are each
    /// deployed at a mined salt. The rwaFiat leg, the premium and the Issuer come from the
    /// `[currency.<chainId>]` table, so each chain names its own Issuer.
    function resolveCurrency(
        string memory toml,
        uint256 chainId,
        address rateSource_,
        address ssammHook_,
        address varqHook_
    ) internal view returns (ViFiFactory.CurrencyParams memory p) {
        string memory chain = _currencyChainTable(toml, chainId);
        p.currencyName = toml.readString(".currency.currency_name");
        p.rwaFiat = toml.readAddress(string.concat(chain, ".rwa"));
        p.rateSource = rateSource_;
        p.issuer = _chainIssuer(toml, chain);
        p.provision = _tolerantUint(toml, ".currency.genesis.provision");
        p.premium = _tolerantUint(toml, string.concat(chain, ".premium"));
        p.buffer = _tolerantUint(toml, ".currency.genesis.buffer");
        p.gamma = _tolerantUint(toml, ".currency.fee.gamma");
        // Per currency, beside `gamma`: the first value of a floor the Curator can move later. It is a
        // WAD fraction of the genesis invariant of the currency's ssAMM pool, 10% by default.
        // `MetaVifi.registerCurrency` refuses one outside `[termination]`'s band by name.
        p.thetaMin = _tolerantUint(toml, ".currency.theta_min");
        p.alphaBps = _tolerantUint(toml, ".currency.fee.alpha_bps");
        p.ssammA = _tolerantUint(toml, ".currency.ssamm.amplification");
        p.ssammFee = _tolerantUint(toml, ".currency.ssamm.fee");
        p.ssammHook = ssammHook_;
        p.varqHook = varqHook_;
        // A plain narrowing cast does not revert on overflow, so a fee or spacing
        // past the uint24/int24 range silently became a different, smaller value instead of a
        // refusal. SafeCast reverts on the overflow instead.
        p.vpammFee = SafeCast.toUint24(_tolerantUint(toml, ".currency.vpamm.fee"));
        p.vpammTickSpacing = SafeCast.toInt24(toml.readInt(".currency.vpamm.tick_spacing"));

        // The issuer is the only free input here that nothing downstream checks by name: it
        // funds the genesis USDC stake and rwaFiat leg and owns the genesis Guarantor shares (D116).
        // Any non-zero address is accepted on every chain, an EOA included.
        require(p.issuer != address(0), "issuer");
    }

    /// @dev The Issuer named by the `[currency.<chainId>]` table at `chain`, refused by name when the
    /// table has no `issuer` key rather than surfacing as a parse error.
    function _chainIssuer(string memory toml, string memory chain) private view returns (address) {
        string memory key = string.concat(chain, ".issuer");
        require(StdConstants.VM.keyExistsToml(toml, key), "issuer: not set for this chain");
        return toml.readAddress(key);
    }

    /// @notice Build admission or issuer-permit params using the core's pinned OracleGate.
    function resolveAdmissionCurrency(
        string memory toml,
        uint256 chainId,
        MetaVifi _metaVifi,
        address ssammHook_,
        address varqHook_
    ) internal view returns (ViFiFactory.CurrencyParams memory) {
        return resolveCurrency(toml, chainId, address(_factoryOracleGate(_metaVifi)), ssammHook_, varqHook_);
    }

    /// @notice The ssAMM commitment lock `tau` of whichever VFE `toml` describes, seconds, from
    /// `[currency.ssamm].commitment_lock` (D117).
    /// @dev Separate from `resolveCurrency` because `tau` is a parameter of the ssAMM proxy,
    /// not a registration parameter: the mine needs it before the hook exists.
    /// @dev GUARDED HERE BECAUSE THE DOWNSTREAM REFUSAL COMES TOO LATE. `ViFiFactory.createCurrency`
    /// does refuse a hook under canon's one-day floor by name (`Factory__CommitmentLockTooShort`) and above the
    /// 90-day ceiling (`Factory__CommitmentLockTooLong`) -- but only
    /// after the hook has already been mined and deployed at real broadcast cost, since `tau` is
    /// unbounded in the hook's own `initialize` and the factory reads it back off the deployed hook.
    /// A missing or misspelled key parses to zero, which is exactly the value that would otherwise
    /// burn a mine and a deployment before failing, so this reads and refuses before either runs.
    function resolveCommitmentLock(string memory toml) internal pure returns (uint256 v) {
        v = _tolerantUint(toml, ".currency.ssamm.commitment_lock");
        require(v >= SSAMM_MIN_COMMITMENT_LOCK && v <= SSAMM_MAX_COMMITMENT_LOCK, "commitment_lock");
    }

    /// @notice The rwaFiat amount D116's genesis seed will pull from `p.issuer`, at rate `oR`,
    /// mirroring `ViFiFactory.seedAmounts`'s formula before the currency exists for that function
    /// to read an `id` off. Lets the currency scripts size the Issuer's Permit2 approval and
    /// signed permit before broadcasting the registration.
    /// @dev `wF` IS RECOMPUTED FROM `p`, NOT READ BACK, for `seedAmounts`'s own reason: it is the
    /// number `registerCurrency` is about to mint and keep, not a live re-derivation, so `oR`
    /// should be the rate the registration itself will read (the gate's current rate for the
    /// currency).
    /// @dev THE SCALE IS READ LIVE OFF THE TOKEN, the same call `ssAMMHook.wadScales()` freezes at
    /// `initialize` (`ssAMMHook.wadScale`'s own doc): `10 ** (18 - decimals())`. This agrees with
    /// the frozen pair as long as `rwaFiat`'s `decimals()` does not change between this read and
    /// registration, which `wadScale` already assumes.
    function previewSeedRwaAmount(ViFiFactory.CurrencyParams memory p, uint256 oR)
        internal
        view
        returns (uint256 rwaAmount)
    {
        uint256 wF = GenesisMath.construct(p.provision * USDC_TO_WAD, oR, p.premium, p.buffer).wF;
        uint256 scale = 10 ** (18 - IERC20Metadata(p.rwaFiat).decimals());
        rwaAmount = Math.ceilDiv(wF, scale);
    }

    /// @notice The rwaFiat the Issuer's genesis seed pulls, at the file's `genesis_rate`: what it
    /// approves Permit2 for and caps its signed permit at.
    /// @dev EXACT, NOT AN ESTIMATE. The Curator's admission batch registers the gate at
    /// `genesis_rate`, binds the proof request and creates the currency in one transaction, and no
    /// proof can publish before its request is bound, so the rate `createCurrency` reads is the
    /// genesis rate. The scale is read live off the file's `rwa` for this chain.
    function seedAmountAtGenesis(string memory toml, uint256 chainId) internal view returns (uint256) {
        ViFiFactory.CurrencyParams memory p = resolveCurrency(toml, chainId, address(0), address(0), address(0));
        return previewSeedRwaAmount(p, resolveZkOracle(toml).genesisRate);
    }

    /// @notice The mock USDC `PrepareSepoliaMocks` mints to the deployer: the float, the four shipped
    /// Issuers' stakes and the PoolManager's USDC.
    function sepoliaUsdcStarter() internal pure returns (uint256) {
        return SEPOLIA_FLOAT_USDC + SEPOLIA_ISSUER_STAKES_USDC + SEPOLIA_POOL_MANAGER_USDC;
    }

    /// @notice The rwaFiat `PrepareSepoliaFiat` mints to the deployer for one currency, at the token's own
    /// decimals: at least the Issuer's genesis seed, read from the currency file.
    /// @dev ONLY FIELDS THE STEP 0 BOOTSTRAP HAS: `[currency.rwaFiat].decimals`, `provision`, `buffer` and
    /// `genesis_rate`. The premium lives in `[currency.<chainId>]` and may not exist yet, so the seed is
    /// sized at the largest premium genesis accepts (the largest `O_R + I_R` for which the vpAMM seed and
    /// the Issuer's fiat still fit inside the mint), and so covers any premium the file may later carry.
    /// The surplus over the seed at the file's own premium stays with the deployer.
    function sepoliaFiatStarter(string memory toml) internal view returns (uint256) {
        (,, uint8 decimals) = resolveRwaFiatMeta(toml);
        uint256 genesisRate = _tolerantUint(toml, ".zk_oracle.genesis_rate");
        require(genesisRate > ORACLE_RATE_FLOOR && genesisRate < ORACLE_RATE_CEILING, "genesis_rate range");
        uint256 buffer = _tolerantUint(toml, ".currency.genesis.buffer");
        require(buffer < GenesisMath.WAD, "buffer");
        uint256 provisionWad = _tolerantUint(toml, ".currency.genesis.provision") * USDC_TO_WAD;

        uint256 oneMinusBuffer = GenesisMath.WAD - buffer;
        // Solving "vpAMM seed + Issuer fiat <= mint" for `O_R + I_R` gives this factor of two.
        uint256 twiceRate = 2 * genesisRate;
        uint256 rateCeiling =
            Math.mulDiv(twiceRate, oneMinusBuffer, oneMinusBuffer + GenesisMath.IOTA, Math.Rounding.Ceil);
        uint256 issuerShareWad = Math.mulDiv(GenesisMath.IOTA, provisionWad, GenesisMath.WAD, Math.Rounding.Ceil);
        uint256 seedWad = Math.mulDiv(issuerShareWad, rateCeiling, GenesisMath.WAD, Math.Rounding.Ceil);
        return Math.ceilDiv(seedWad, 10 ** (18 - decimals));
    }

    /// @notice Refuses an Issuer whose `token` balance is short of one genesis leg, and returns the balance.
    /// @dev ONE RULE ON EVERY CHAIN. `approve-issuer` mints nothing, Base Sepolia included: the Issuer
    /// already holds its USDC stake and rwaFiat seed, and on the testnet the deploy key transfers them
    /// from its step 0 mint.
    function checkIssuerBalance(address token, address issuer, uint256 amount) internal view returns (uint256 balance) {
        balance = IERC20(token).balanceOf(issuer);
        require(balance >= amount, "issuer balance");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The Issuer's seed permit             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The Permit2 nonce an Issuer signs its seed for `currencyName` under, through
    /// `keeper_` on `chainId`.
    /// @dev DETERMINISTIC, SO AT MOST ONE VERSION SEEDS. Permit2's nonces are unordered bits, and
    /// every `sign-issuer-permit` run for the currency (a later deadline, re-mined hooks) signs the
    /// same bit. A re-sign does not revoke an earlier version: each stays redeemable until one is
    /// redeemed, which spends the bit for all of them, or until its own deadline passes. Never
    /// invalidate the bit by hand: that also refuses every later re-sign through this keeper.
    /// @dev PER KEEPER, BECAUSE PERMIT2 OUTLIVES A GENESIS. Every genesis deploys a new keeper but
    /// reuses the chain's Permit2, where the bit an earlier keeper's admission spent stays spent;
    /// without the keeper, the same Issuer could never re-sign that currency after a redeploy.
    function issuerPermitNonce(VifiKeeper keeper_, string memory currencyName, uint256 chainId)
        internal
        pure
        returns (uint256)
    {
        return uint256(keccak256(abi.encode("vifi.issuer-permit", address(keeper_), currencyName, chainId)));
    }

    /// @notice The digest the Issuer signs to consent to funding exactly `p` at `genesisRate`
    /// through `keeper_`: the USDC stake, then the rwaFiat seed, in `VifiKeeper`'s order.
    function issuerPermitDigest(
        VifiKeeper keeper_,
        ViFiFactory.CurrencyParams memory p,
        uint256 genesisRate,
        VifiKeeper.IssuerPermit memory permit
    ) internal view returns (bytes32) {
        return Permit2Digest.seedDigest(
            block.chainid,
            Addresses.PERMIT2,
            address(keeper_),
            p,
            genesisRate,
            issuerPermitted(keeper_, p, permit),
            permit.nonce,
            permit.deadline
        );
    }

    /// @notice The typed data (`eth_signTypedData_v4` JSON) whose EIP-712 hash is `issuerPermitDigest`.
    /// @dev What the Issuer's wallet signs. The permit's `signature` field plays no part in it.
    function issuerPermitTypedData(
        VifiKeeper keeper_,
        ViFiFactory.CurrencyParams memory p,
        uint256 genesisRate,
        VifiKeeper.IssuerPermit memory permit
    ) internal view returns (string memory) {
        return Permit2Digest.typedDataJson(
            block.chainid,
            Addresses.PERMIT2,
            address(keeper_),
            p,
            genesisRate,
            issuerPermitted(keeper_, p, permit),
            permit.nonce,
            permit.deadline
        );
    }

    /// @notice The two token caps an Issuer permit covers: the USDC stake, then the rwaFiat seed, in
    /// `VifiKeeper`'s order.
    function issuerPermitted(
        VifiKeeper keeper_,
        ViFiFactory.CurrencyParams memory p,
        VifiKeeper.IssuerPermit memory permit
    ) internal view returns (ISignatureTransfer.TokenPermissions[] memory permitted) {
        permitted = new ISignatureTransfer.TokenPermissions[](2);
        permitted[0] = ISignatureTransfer.TokenPermissions({token: keeper_.usdc(), amount: permit.usdcAmount});
        permitted[1] = ISignatureTransfer.TokenPermissions({token: p.rwaFiat, amount: permit.rwaAmount});
    }

    /// @notice Refuses an admission whose Issuer permit `createCurrency` would refuse, naming the
    /// step that fixes it, before a Curator batch is written.
    /// @dev `genesisRate` is the rate the batch registers on the gate. `seed` is the rwaFiat seed;
    /// the USDC stake is `GenesisMath.issuerUsdc`. `delay` is the Curator's execution delay: a
    /// scheduled admission redeems the permit only after it, so the deadline must fall later.
    function checkIssuerPermit(
        VifiKeeper keeper_,
        ViFiFactory.CurrencyParams memory p,
        uint256 genesisRate,
        VifiKeeper.IssuerPermit memory permit,
        uint256 seed,
        uint32 delay
    ) internal view {
        uint256 stake = GenesisMath.issuerUsdc(p.provision);
        IERC20 usdc = IERC20(keeper_.usdc());
        require(p.rwaFiat != address(usdc), "rwaFiat is the core USDC");
        require(usdc.balanceOf(p.issuer) >= stake, "issuer USDC balance: run approve-issuer");
        require(usdc.allowance(p.issuer, Addresses.PERMIT2) >= stake, "issuer USDC approval: run approve-issuer");
        require(IERC20(p.rwaFiat).balanceOf(p.issuer) >= seed, "issuer rwa balance: run approve-issuer");
        require(IERC20(p.rwaFiat).allowance(p.issuer, Addresses.PERMIT2) >= seed, "issuer approval: run approve-issuer");
        require(permit.usdcAmount >= stake, "issuer permit below the USDC stake: run sign-issuer-permit");
        require(permit.rwaAmount >= seed, "issuer permit below the seed: run sign-issuer-permit");
        require(
            permit.deadline > block.timestamp + delay, "issuer permit expires before admission: re-sign it later-dated"
        );
        uint256 bitmap = ISignatureTransfer(Addresses.PERMIT2).nonceBitmap(p.issuer, permit.nonce >> 8);
        require(bitmap & (1 << (permit.nonce & 0xff)) == 0, "issuer permit nonce spent: run sign-issuer-permit");
        require(
            permit2Accepts(p.issuer, issuerPermitDigest(keeper_, p, genesisRate, permit), permit.signature),
            "issuer permit signature: run sign-issuer-permit"
        );
    }

    /// @notice Whether Permit2 accepts `signature` from `signer` over `digest`.
    /// @dev RESTATES PERMIT2'S `SignatureVerification.verify`, which OpenZeppelin's checker does
    /// not match: a signer with code is asked through EIP-1271 only, and an ECDSA signature may be
    /// 65 bytes or the 64-byte EIP-2098 form.
    function permit2Accepts(address signer, bytes32 digest, bytes memory signature) internal view returns (bool) {
        if (signer.code.length != 0) return SignatureChecker.isValidERC1271SignatureNow(signer, digest, signature);
        bytes32 r;
        bytes32 s;
        uint8 v;
        if (signature.length == 65) {
            (r, s) = abi.decode(signature, (bytes32, bytes32));
            v = uint8(signature[64]);
        } else if (signature.length == 64) {
            bytes32 vs;
            (r, vs) = abi.decode(signature, (bytes32, bytes32));
            s = vs & bytes32(type(uint256).max >> 1);
            v = uint8(uint256(vs >> 255)) + 27;
        } else {
            return false;
        }
        address recovered = ecrecover(digest, v, r, s);
        return recovered != address(0) && recovered == signer;
    }

    /// @notice The rwaFiat leg's ERC-20 metadata for whichever VFE `toml` describes, from the
    /// currency-global `[currency.rwaFiat]` table.
    /// @dev READ BY THE TESTNET MOCK DEPLOYS, so the mock's name, symbol and width come from the
    /// currency file rather than from a Makefile argument. The width is bounded where the ssAMM's
    /// `10 ** (18 - decimals)` scale is sized: zero, or a value solc cannot hold, seeds the stable
    /// pool at the wrong price.
    function resolveRwaFiatMeta(string memory toml)
        internal
        view
        returns (string memory name, string memory symbol, uint8 decimals)
    {
        name = toml.readString(".currency.rwaFiat.name");
        symbol = toml.readString(".currency.rwaFiat.symbol");
        uint256 dp = toml.readUint(".currency.rwaFiat.decimals");
        require(dp > 0 && dp <= 18, "fiat decimals");
        // forge-lint: disable-next-line(unsafe-typecast) , guarded to [1, 18] above
        decimals = uint8(dp);
    }

    /// @dev The `[currency.<chainId>]` table's key path, refused by name when the currency has
    /// no table for this chain rather than surfacing as a parse error on its first key.
    function _currencyChainTable(string memory toml, uint256 chainId) private view returns (string memory chain) {
        chain = string.concat(".currency.", StdConstants.VM.toString(chainId));
        require(StdConstants.VM.keyExistsToml(toml, chain), "currency: no table for this chain");
    }

    /// @dev TOML's integer range cannot hold a WAD (`i64` tops out near 9.22e18), so the
    /// large params are stored as quoted decimal strings and the small ones as bare
    /// integers. This accepts either shape — section 8's `parseTomlUint` ->
    /// `parseDecimalUint(parseTomlString(...))` fallback — so an operator who quotes a
    /// value that happened to fit is not punished for consistency.
    function _tolerantUint(string memory toml, string memory key) private pure returns (uint256) {
        try StdConstants.VM.parseTomlUint(toml, key) returns (uint256 value) {
            return value;
        } catch {
            return StdConstants.VM.parseUint(StdConstants.VM.parseTomlString(toml, key));
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Network resolution                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The network config for `chainId`. A chain with none gets an empty one rather
    /// than a revert, so every dependency there is the operator's to supply.
    /// @dev THE ONE PLACE A CHAIN ID SELECTS A PROTOCOL ADDRESS; adding a network is one more
    /// branch here and nothing else. The addresses are `script/helpers/Addresses.sol`'s evidence-carrying
    /// constants, only selected here. A zero field is not a gap: it is the dependency the
    /// network does not rent, which `resolve` then requires as an argument.
    /// @dev BASE SEPOLIA LEAVES USDC UNMAPPED ON PURPOSE, though Circle deploys it there: its
    /// faucet cannot fund a mainnet-sized provision, so the testnet runs over the
    /// `PrepareSepoliaMocks` `MockUSDC` and a run that forgets `USDC=` is refused, not rebound.
    function networkConfig(uint256 chainId) internal pure returns (NetworkConfig memory network) {
        if (chainId == Addresses.BASE) {
            network = NetworkConfig({
                usdc: Addresses.USDC, poolManager: Addresses.POOL_MANAGER, aycVenue: Addresses.MORPHO_PRIME_USDC
            });
        } else if (chainId == Addresses.BASE_SEPOLIA) {
            network.poolManager = Addresses.POOL_MANAGER_BASE_SEPOLIA;
        }
    }

    /// @notice One chain-varying dependency, resolved by the same rule on every chain: the
    /// network's address where it rents one, the operator's argument where it does not.
    /// @dev BOTH MISMATCHES REFUSE rather than pick a side. A supplied address over a mapped
    /// one is refused, so a mainnet run cannot be pointed at a mock; a missing address over an
    /// unmapped one is refused, so a testnet run cannot fall back to a token it never meant.
    /// The result must hold code because every constructor downstream only zero-checks it.
    function resolve(address mapped, address supplied, string memory name) internal view returns (address resolved) {
        if (mapped != address(0)) {
            require(supplied == address(0), string.concat(name, ": mapped on this chain, drop the argument"));
            resolved = mapped;
        } else {
            require(supplied != address(0), string.concat(name, ": unmapped on this chain, pass it"));
            resolved = supplied;
        }
        require(resolved.code.length > 0, name);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Pre-broadcast guards                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The rented contract `MetaVifi`'s constructor stores without calling.
    /// @dev Refuses a chain with no network config as readily as a wrong RPC or a stale edit: a
    /// zero address holds no code either, and that would otherwise surface on a user's first
    /// swap rather than here. The escrow asset is not here because `resolve` already checks it.
    function checkRentedInfra() internal view {
        NetworkConfig memory network = networkConfig(block.chainid);
        require(network.poolManager.code.length > 0, "poolmanager");
    }

    /// @notice The eight delegatecalled libraries `MetaVifi`'s bytecode carries a link-time
    /// address for.
    /// @dev THE ONE GUARD THAT CATCHES A SILENT MISLINK, and the reason it is worth the
    /// bytes. `foundry.toml` explains that a `libraries = [...]` pin (or a `--libraries`
    /// flag) supplies an address that is never verified: link the wrong one and `MetaVifi`
    /// deploys clean, then `DELEGATECALL`s an address with no code — which SUCCEEDS with
    /// empty returndata rather than reverting, so `putFloat`, the impairment waterfall and
    /// `terminate` would silently do nothing. Under the auto-link path
    /// `script/deploy/DeployVifi.s.sol` uses this cannot happen, and that is precisely why the
    /// check belongs here: it is what makes a future operator's deviation from that path
    /// fail loudly instead of quietly.
    /// @dev IT FIRES, measured rather than assumed. `DeployVifi` run against anvil with
    /// `--libraries src/lib/AirlockLib.sol:AirlockLib:0x...dEaD` reverts `airlocklib` before
    /// a transaction is sent; without this guard that same invocation deploys a live,
    /// silently broken core.
    /// @dev `src/lib/CoreLib.sol` IS ABSENT ON PURPOSE. It is `internal` throughout, so solc
    /// inlines it into every caller and its artifact is a 57-byte stub nobody links. There
    /// is no address to check.
    function checkLibraryLinks() internal view {
        require(address(AycLib).code.length > 0, "ayclib");
        require(address(AirlockLib).code.length > 0, "airlocklib");
        require(address(WaterfallLib).code.length > 0, "waterfalllib");
        require(address(TerminationLib).code.length > 0, "terminationlib");
        require(address(OtcLib).code.length > 0, "otclib");
        require(address(GuarantorLib).code.length > 0, "guarantorlib");
        require(address(VARQLib).code.length > 0, "varqlib");
        require(address(MintLib).code.length > 0, "mintlib");
    }

    /// @notice The link-time address of each delegatecalled library, read back off the
    /// linked bytecode rather than recomputed.
    /// @dev `address(SomeLibrary)` is the ONLY way to observe this. The value is patched into
    /// the caller's own creation code at link time, so taking the address here makes the
    /// consuming script carry a link reference of its own — which is exactly what forces
    /// forge to place all eight even on a run that only prints them. Wrapped as functions so
    /// a script never has to import the libraries it does not otherwise touch.
    function aycLib() internal pure returns (address) {
        return address(AycLib);
    }

    function airlockLib() internal pure returns (address) {
        return address(AirlockLib);
    }

    function waterfallLib() internal pure returns (address) {
        return address(WaterfallLib);
    }

    function terminationLib() internal pure returns (address) {
        return address(TerminationLib);
    }

    function otcLib() internal pure returns (address) {
        return address(OtcLib);
    }

    function guarantorLib() internal pure returns (address) {
        return address(GuarantorLib);
    }

    function varqLib() internal pure returns (address) {
        return address(VARQLib);
    }

    function mintLib() internal pure returns (address) {
        return address(MintLib);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      VifiGovernance                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Canon's role store, and the FIRST contract a deployment creates: the core takes
    /// its address as a constructor immutable, so it cannot be deployed after.
    /// @dev NO POST-DEPLOY READBACK, for `metaVifi`'s reason: the appointment, the execution
    /// window and both delays are constructor-set (genesis passes zero delays; see `GenesisParams`), and the
    /// constructor refuses each out-of-range value by name before a transaction is broadcast.
    function governance(VifiGovernance.Appointment memory a, VifiGovernance.Delays memory d, uint32 window)
        internal
        returns (VifiGovernance)
    {
        return new VifiGovernance(a, d, window);
    }

    /// @notice Writes canon's role-to-selector table onto the core.
    /// @dev A SEPARATE FUNCTION FROM `governance` BECAUSE IT IS A SEPARATE TRANSACTION, and one
    /// that must be in the same broadcast: the binder is `onlyAuthorized` and runs once, so a
    /// deploy that ends before it runs leaves every gated selector at `AccessManager`'s
    /// `ADMIN_ROLE` default — a protocol where the Curator, Allocator and Guardian can do nothing
    /// at all and only the Admin functions. Split so a test can drive the halves apart.
    /// @dev The binder is the Admin's and refuses a second run. The deploy key passes it because
    /// `soloAppointment` seated it as Admin; `sweepRoles` moves the seat at the end of genesis.
    function bindGovernance(VifiGovernance gov, MetaVifi meta) internal {
        gov.bindMetaVifi(address(meta));
    }

    /// @notice The deploy-time role table: the signing key in all five seats.
    /// @dev WHAT IT IS FOR. The binders above are the Admin's and the deploy needs them in one
    /// broadcast, so the signing key has to hold `ADMIN_ROLE` while the script runs. Appointing
    /// the configured holders directly would make the deploy work only when the signer happens
    /// to be one of them. Seating the deploy key
    /// everywhere makes the binders work by construction and leaves the configured table to the
    /// sweep.
    function soloAppointment(address deployer) internal pure returns (VifiGovernance.Appointment memory a) {
        a.admin = deployer;
        a.owner = deployer;
        a.curator = deployer;
        a.allocator = deployer;
        a.guardian = deployer;
    }

    /// @notice Hands every role from the deploy key to its configured holder, in the last calls of
    /// the deploy broadcast.
    /// @dev WHAT IT DOES. Grants first, then revocations, then `ADMIN_ROLE` last. The order is
    /// forced by the role tree rather than chosen: `OWNER_ROLE` administers the Curator and the
    /// Allocator and `ADMIN_ROLE` administers the Owner and the Guardian, so `deployer` has to
    /// keep each administering role alive until after the last call that needs it. Dropping Admin
    /// first would strand every revocation below it and leave the deploy key seated forever.
    /// @dev WHY NO ROLE-GRANT-DELAY GUARD. A grant that had to wait would be a lock-out: the new holder
    /// would not be live when the deploy key stood down. It cannot happen here. `_setGrantDelay`
    /// goes through `Time.withUpdate`, which applies OpenZeppelin's `minSetback()` of 5 days to
    /// every change including the constructor's own, so every role grant delay reads **zero** for the
    /// first five days whatever the role grant delay is set to (`VifiGovernance`'s header). The
    /// sweep runs inside the deploy transaction, which is always inside that window.
    /// @dev THE CURATOR'S EXECUTION DELAY IS CARRIED, not reset. It is a property of the member
    /// rather than of the role, so re-granting without `d.curator` would silently hand the
    /// Curator an instant one. A deployment run by a script passes zero here, and the Owner sets the real
    /// delay afterwards (`curatorDelayCalls`).
    /// @dev EACH REVOCATION IS SKIPPED WHERE THE HOLDER IS ALREADY THE DEPLOY KEY, which is the
    /// single-signer testnet posture. Revoking there would empty the seat rather than move it.
    function sweepRoles(
        VifiGovernance gov,
        VifiGovernance.Appointment memory to,
        VifiGovernance.Delays memory d,
        address deployer
    ) internal {
        gov.grantRole(gov.CURATOR_ROLE(), to.curator, d.curator);
        gov.grantRole(gov.ALLOCATOR_ROLE(), to.allocator, 0);
        gov.grantRole(gov.GUARDIAN_ROLE(), to.guardian, 0);
        gov.grantRole(gov.OWNER_ROLE(), to.owner, 0);

        if (to.curator != deployer) gov.revokeRole(gov.CURATOR_ROLE(), deployer);
        if (to.allocator != deployer) gov.revokeRole(gov.ALLOCATOR_ROLE(), deployer);
        if (to.guardian != deployer) gov.revokeRole(gov.GUARDIAN_ROLE(), deployer);
        if (to.owner != deployer) gov.revokeRole(gov.OWNER_ROLE(), deployer);

        gov.grantRole(gov.ADMIN_ROLE(), to.admin, 0);
        if (to.admin != deployer) gov.revokeRole(gov.ADMIN_ROLE(), deployer);
    }

    /// @notice Phase 1 in one call, in the only order the dependencies allow: governance, core,
    /// vpAMM door, factory, the core's role table, every one-shot pointer, the oracle gate, and
    /// last the role sweep. No AYC venue is listed here: listing is the Curator Safe's own
    /// delayed call, afterward (`listAdapterCall`).
    /// @dev `deployer` is the key sending every call. `soloAppointment` seats it in all five roles,
    /// so every binder below passes, including `bindOracleGate` (the Admin's). `sweepRoles` then
    /// hands each role to `p.appointment` and stands the key down. Anything bound here is bound by
    /// the deployer, once; anything after is governance's.
    /// @dev The door is a proxy that its beacon creates. Each hook logic goes through `Addresses.CREATE2_PROXY`,
    /// because forge records a salted `new` in a broadcast as a plain CREATE from the signer (see
    /// `ssammLogicViaProxy`).
    function genesis(GenesisParams memory p, address deployer) internal returns (Genesis memory g) {
        checkDeployerIsNotHolder(p.appointment, deployer);
        g.governance = governance(soloAppointment(deployer), p.delays, p.executionWindow);
        // The timelock takes the configured holders, never the deploy key.
        g.upgradeTimelock = upgradeTimelock(p.upgradeDelay, p.appointment.owner, p.appointment.guardian, deployer);
        g.metaVifi = metaVifi(
            p.rrMax,
            p.usdc,
            address(g.governance),
            p.pauseMax,
            p.defendWindow,
            p.defendCapBps,
            p.termination,
            p.ramp,
            address(g.upgradeTimelock)
        );
        g.ssammBeacon = _genesisSsammBeacon(address(g.metaVifi));
        g.varqBeacon = _genesisVarqBeacon(address(g.metaVifi));
        g.vpammBeacon = _genesisVpammBeacon(address(g.metaVifi));
        (, uint256 doorSalt) = minevpAMMHook(g.vpammBeacon, 0);
        g.door = address(vpammHook(g.vpammBeacon, bytes32(doorSalt)));
        g.oracleGate = oracleGate(address(g.metaVifi));
        bindOracleGate(g.governance, address(g.oracleGate));
        g.factory = factory(
            g.metaVifi,
            p.maxGamma,
            g.door,
            address(g.oracleGate),
            address(g.ssammBeacon),
            address(g.varqBeacon),
            address(g.vpammBeacon)
        );
        bindGovernance(g.governance, g.metaVifi);
        bindFactory(g.metaVifi, g.factory);
        g.keeper = keeper(g.metaVifi, g.factory);
        bindKeeper(g.governance, g.metaVifi, g.keeper);
        g.vault = vault(g.metaVifi, g.governance, p.cooldown, p.epochLength);
        // Fees go in before the bind: a bound vault takes deposits from anyone.
        applyVaultFees(g.vault, p.entryBps, p.exitBps, p.mgmtBps, p.perfBps);
        bindVault(g.metaVifi, g.vault);
        bindVaultGovernance(g.governance, g.vault);
        sweepRoles(g.governance, p.appointment, p.delays, deployer);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Upgrade authority                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The timelock that alone may upgrade the core.
    /// @dev `proposer` queues an upgrade and may cancel it, `executor` runs it after `delay` and may also
    /// cancel it. `deployer` holds the timelock's admin only long enough to grant that second cancel right,
    /// then renounces it, which leaves the timelock as its own admin. A change of delay or of roles is
    /// therefore itself a delayed call.
    function upgradeTimelock(uint256 delay, address proposer, address executor, address deployer)
        internal
        returns (TimelockController timelock)
    {
        address[] memory proposers = new address[](1);
        proposers[0] = proposer;
        address[] memory executors = new address[](1);
        executors[0] = executor;
        timelock = new TimelockController(delay, proposers, executors, deployer);
        timelock.grantRole(timelock.CANCELLER_ROLE(), executor);
        timelock.renounceRole(timelock.DEFAULT_ADMIN_ROLE(), deployer);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          MetaVifi                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The singleton core, bound to this chain's rented v4 infra, to the escrow asset
    /// `usdc`, and to canon's `RR^max`.
    /// @dev NO POST-DEPLOY READBACK, the v4-periphery `01_PoolManager` shape: `usdc`,
    /// `poolManager` and `rrMax` are all constructor-set immutables, so
    /// re-reading any of them can only ever agree. The free inputs are the two rented
    /// addresses, `usdc` and `rrMax`, guarded by `checkRentedInfra`, by the caller's `resolve`
    /// and by the constructor's own `Core__RrMaxBelowPar` respectively — all before a transaction is
    /// sent. USDC is the escrow asset, never a pool leg, so a mock one changes nothing about the
    /// pools; the AYC venue must be built over the same address, which `ERC4626Adapter` enforces.
    /// @dev THE CALLER'S IDENTITY IS NO LONGER THE REAL ARGUMENT -- `governance` IS. Before M11
    /// `msg.sender` became the core's `deployer` and owned every privileged door forever. Now the
    /// core records `governance` and asks it, so the signing key matters only for the structural
    /// wiring a deploy still has to send, which it can because `genesis` seats it in every role
    /// until `sweepRoles`.
    /// @dev `governance.code.length` IS GUARDED BY THE CONSTRUCTOR, not here. `i_governance` is
    /// immutable and there is no `setAuthority` (D70), so a codeless address would produce a core
    /// whose whole privileged surface is bricked until an upgrade replaces the logic --
    /// `Core__GovernanceHasNoCode` is that refusal, and forge runs it in simulation before
    /// broadcasting anything.
    function metaVifi(
        uint256 rrMax,
        address usdc,
        address governance,
        uint256 pauseMax,
        uint256 defendWindow,
        uint256 defendCapBps,
        TerminationBounds memory termination,
        DataTypes.RampParams memory ramp,
        address upgrader
    ) internal returns (MetaVifi) {
        NetworkConfig memory network = networkConfig(block.chainid);
        MetaVifi implementation = new MetaVifi(
            usdc,
            network.poolManager,
            rrMax,
            governance,
            pauseMax,
            defendWindow,
            defendCapBps,
            _terminationParams(termination),
            upgrader
        );
        // initialize runs inside the proxy's constructor, so no one can call it first.
        return MetaVifi(address(new ERC1967Proxy(address(implementation), abi.encodeCall(MetaVifi.initialize, (ramp)))));
    }

    function _terminationParams(TerminationBounds memory t) private pure returns (MetaVifi.TerminationParams memory) {
        return MetaVifi.TerminationParams({
            thetaMinFloor: t.thetaMinFloor,
            thetaMinCeiling: t.thetaMinCeiling,
            graceWindow: t.graceWindow,
            graceWindowFloor: t.graceWindowFloor,
            graceWindowCeiling: t.graceWindowCeiling,
            pendingLossWindow: t.pendingLossWindow
        });
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        ViFiFactory                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The currency construction path, bound to `meta`.
    /// @dev NO `code.length` GUARD ON `meta`, unlike the adapter seam: the
    /// constructor CALLS `meta_.poolManager()` to read the core's PoolManager rather than
    /// taking one of its own, so a codeless or wrong-shaped core reverts the construction
    /// on its own. The guard would be unreachable.
    /// @dev `door` is the proxy `vpammBeacon_` deployed, `ssammBeacon_` the beacon of the core's ssAMM logic and
    /// `varqBeacon_` that of its VARQ logic, so the core comes first, they second and the factory third. The
    /// factory's constructor checks each beacon and that the door is its beacon's, so a wrong one reverts here.
    function factory(
        MetaVifi meta,
        uint256 maxGamma,
        address door,
        address gate,
        address ssammBeacon_,
        address varqBeacon_,
        address vpammBeacon_
    ) internal returns (ViFiFactory) {
        return new ViFiFactory(meta, maxGamma, door, gate, ssammBeacon_, varqBeacon_, vpammBeacon_);
    }

    /// @notice Binds the factory to the core, one-shot and permanently.
    /// @dev A SEPARATE FUNCTION FROM `factory` BECAUSE IT IS A SEPARATE TRANSACTION, and one
    /// that must be in the same broadcast: `setFactory` is Admin-gated and one-shot, so if the
    /// deploy ends before it runs, only the Admin can ever bind a factory. Split so a test can
    /// drive the two halves apart and prove the binder's own refusals.
    /// @dev No readback of `meta.factory()`: `setFactory` reverts `Core__FactoryAlreadySet` on a
    /// second call and `Core__ZeroFactory` on the empty one, so a successful call has already
    /// proven the write.
    function bindFactory(MetaVifi meta, ViFiFactory f) internal {
        meta.setFactory(address(f));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        VifiKeeper                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The lock opener for genesis, depth and termination (D104), bound to the core's own
    /// PoolManager and governance, and to the chain's canonical Permit2.
    /// @dev NO `code.length` GUARD ON THE CORE, for `factory`'s reason: `meta.poolManager()` and
    /// `meta.governance()` are CALLED here, so a codeless core reverts the deploy on its own.
    /// @dev PERMIT2 IS GUARDED: the constructor only stores it, so on a chain without Permit2 the
    /// keeper would deploy and every admission would fail later.
    function keeper(MetaVifi meta, ViFiFactory f) internal returns (VifiKeeper) {
        require(Addresses.PERMIT2.code.length != 0, "permit2");
        return new VifiKeeper(meta.governance(), meta.poolManager(), meta, f, ISignatureTransfer(Addresses.PERMIT2));
    }

    /// @notice Maps the keeper's gated entries (D112) and binds it to the core, one-shot and
    /// permanently. Both calls are Admin-gated and one-shot; split from `keeper` for
    /// `bindFactory`'s reason.
    /// @dev `setKeeper` is sent from here rather than from `VifiGovernance.bindKeeper` because the
    /// core admits `setKeeper` through `canCall`, which answers `immediate` for the manager itself
    /// only inside `execute`. No readback of `meta.keeper()`: `setKeeper` reverts
    /// `Core__KeeperAlreadySet` on a second call and `Core__ZeroKeeper` on the empty one.
    function bindKeeper(VifiGovernance gov, MetaVifi meta, VifiKeeper k) internal {
        gov.bindKeeper(address(k));
        meta.setKeeper(address(k));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                Share vault ( vifiUSDC )                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice `vifiUSDC`, the LP-facing ERC-7540 share vault, behind its ERC-1967 proxy. An LP deposits into the
    /// address this returns, and never into the logic contract.
    /// @dev THE TIMINGS COME FROM CONFIG AND THE BOUNDS ARE COMPILED. `cooldown` and
    /// `epochLength` are Curator parameters, so they belong in `config.toml`; the [1 day, 30 day]
    /// range and the `cooldown <= epochLength` ordering are bounded in `VifiUSDCStorage`, where
    /// an operator cannot retune them. The cooldown's structural floor -- at or above the slowest
    /// admitted AYC's redemption latency -- is the one bound neither place can check, because
    /// neither can see the admitted set.
    /// @dev NO POST-DEPLOY READBACK. The constructor sets `metaVifi` and `usdc` and refuses a zero address,
    /// and `initialize` sets the epoch genesis inside the proxy's construction and refuses an out-of-range
    /// timing, each by name. Re-asserting either is dead weight that reads as a real threat model.
    function vault(MetaVifi meta, VifiGovernance gov, uint64 cooldown, uint64 epochLength) internal returns (VifiUSDC) {
        VifiUSDC logic = new VifiUSDC(address(meta), address(meta.usdc()), address(gov));
        bytes memory init = abi.encodeCall(VifiUSDC.initialize, (cooldown, epochLength));
        return VifiUSDC(address(new ERC1967Proxy(address(logic), init)));
    }

    /// @notice Writes vifiUSDC's two parameter rows onto governance: the fees to the Owner, the
    /// epoch timing to the Curator. Admin-gated and one-shot, so it has to run inside the
    /// deploy broadcast, before `sweepRoles`.
    function bindVaultGovernance(VifiGovernance gov, VifiUSDC vifiUsdc) internal {
        gov.bindVault(address(vifiUsdc));
    }

    /// @notice Binds the vifiUSDC vault to the core, one-shot and permanently.
    /// @dev A SEPARATE FUNCTION FROM `vault` FOR THE SAME REASON `bindFactory` IS
    /// SEPARATE FROM `factory`: it is a second transaction, and one that must be in the same
    /// broadcast. `setVault` is Admin-gated, so a deploy that ends before it runs
    /// leaves `putFloat` callable by nobody until the Admin binds it — and since it is also
    /// one-shot, the first vifiUSDC the Admin binds is the only one there will ever be.
    /// @dev No readback of `meta.vault()`: the binder reverts
    /// `Core__VaultAlreadySet` on a second call and `Core__ZeroVault` on the empty one,
    /// so a successful call has already proven the write.
    function bindVault(MetaVifi meta, VifiUSDC vifiUsdc) internal {
        meta.setVault(address(vifiUsdc));
    }

    /// @notice The epoch machine's two Curator timings from `config.toml`, seconds.
    function vaultEpochs(string memory toml) internal pure returns (uint64 cooldown, uint64 epochLength) {
        cooldown = SafeCast.toUint64(_tolerantUint(toml, ".vault_epochs.cooldown_seconds"));
        epochLength = SafeCast.toUint64(_tolerantUint(toml, ".vault_epochs.epoch_length_seconds"));
    }

    /// @notice The four G-50 fee rows from `config.toml`, basis points.
    /// @dev The entry fee and the exit fee must each cover half of five times the depth NAV cap.
    function vaultFees(string memory toml)
        internal
        pure
        returns (uint16 entryBps, uint16 exitBps, uint16 mgmtBps, uint16 perfBps)
    {
        entryBps = SafeCast.toUint16(_tolerantUint(toml, ".vault_fees.entry_bps"));
        exitBps = SafeCast.toUint16(_tolerantUint(toml, ".vault_fees.exit_bps"));
        mgmtBps = SafeCast.toUint16(_tolerantUint(toml, ".vault_fees.management_bps"));
        perfBps = SafeCast.toUint16(_tolerantUint(toml, ".vault_fees.performance_bps"));
        uint256 minimumLegFee = Math.ceilDiv(DEPTH_NAV_CAP_BPS * DEPTH_FEE_FLOOR_MULTIPLE, DEPTH_FEE_FLOOR_LEGS);
        require(entryBps >= minimumLegFee, "entry fee floor");
        require(exitBps >= minimumLegFee, "exit fee floor");
    }

    /// @notice Apply the configured fees.
    /// @dev NO ZERO-FEE SHORTCUT. `vaultFees` refuses any row whose entry fee or exit fee is under its
    /// share of the depth floor, so a parsed row is never all zero, and the vault refuses such a row itself.
    function applyVaultFees(VifiUSDC vifiUsdc, uint16 entryBps, uint16 exitBps, uint16 mgmtBps, uint16 perfBps)
        internal
    {
        vifiUsdc.setFees(entryBps, exitBps, mgmtBps, perfBps);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          ViFiLens                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The read lens, bound to `meta`.
    /// @dev NO `code.length` GUARD AND NO CORE-SIDE BINDING, and both are
    /// properties of the lens rather than omissions. The lens is
    /// unprivileged, stateless and replaceable: it holds no allowance, takes
    /// no core role, and no `setLens` binder exists on `MetaVifi`, so there
    /// is no one-shot transaction to pair with the deploy and no permission a
    /// wrong core address could spend. The only free input is the core
    /// address, which the script refuses before the broadcast: a zero one at
    /// the constructor, a codeless one at the script's seam.
    function lens(MetaVifi meta) internal returns (ViFiLens) {
        return new ViFiLens(meta);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        AYC adapter                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The venue an AYC adapter wraps: the ERC-4626 contract that earns the yield. Zero takes the
    /// network's default venue. Any other venue must be that default or sit in
    /// `[ayc.venues.<chainId>].approved`.
    /// @dev A VENUE IS CUSTODY. The adapter gives it an unlimited USDC approval, and `asset() == USDC`
    /// is the only property the adapter checks, so a look-alike venue passes it. The approved list is
    /// in the tagged config, so adding a venue is a reviewed release. A venue whose share unit is worth
    /// more than one raw USDC is refused: a deposit into it loses the rounding of that share unit, which
    /// the adapter's deposit bound would then refuse.
    function resolveAycVenue(string memory toml, uint256 chainId, address supplied)
        internal
        view
        returns (address venue)
    {
        address mapped = networkConfig(chainId).aycVenue;
        if (supplied == address(0)) {
            require(mapped != address(0), "venue: unmapped on this chain, pass it");
            venue = mapped;
        } else {
            require(supplied == mapped || _approvedVenue(toml, chainId, supplied), "venue: not approved for this chain");
            venue = supplied;
        }
        require(venue.code.length > 0, "venue");
        require(IERC4626(venue).previewDeposit(AYC_PAR_PROBE) >= AYC_PAR_PROBE, "venue: share unit above 1 raw USDC");
    }

    function _approvedVenue(string memory toml, uint256 chainId, address venue) private view returns (bool) {
        string memory key = string.concat(".ayc.venues.", StdConstants.VM.toString(chainId), ".approved");
        if (!StdConstants.VM.keyExistsToml(toml, key)) return false;
        address[] memory approved = toml.readAddressArray(key);
        for (uint256 i = 0; i < approved.length; i++) {
            if (approved[i] == venue) return true;
        }
        return false;
    }

    /// @notice The yielding-collateral venue, as an ERC-4626 adapter over `venue`.
    /// @dev The adapter's asset is read off the core, so this recipe cannot disagree with the
    /// contract that funds it: `ERC4626Adapter__AssetMismatch` is what refuses a venue built over anything else.
    function aycAdapter(MetaVifi meta, address venue) internal returns (ERC4626Adapter) {
        return new ERC4626Adapter(address(meta), address(meta.usdc()), venue);
    }

    /// @notice The yielding-collateral venue that holds sUSDS and trades it for USDC through Sky's PSM3. Base mainnet
    /// only: Sky has no Base Sepolia deployment, so the three addresses it is given are Base's.
    /// @dev `maxPremiumBps` comes from `[ayc].susds_max_premium_bps`. The adapter refuses every deposit once the
    /// live rate prices sUSDS above that bound, so a bound the rate has already passed is refused here, at the
    /// deploy, and not at the first `deployIdle`. The check mirrors the adapter's own minimum out for one USDC.
    /// The adapter gives PSM3 an unlimited approval of both tokens in its constructor, so there is no venue to
    /// approve: the listing is the Curator's own door (`listAdapterCall`).
    function susdsAdapter(MetaVifi meta, string memory toml, uint256 chainId) internal returns (SusdsAdapter) {
        require(chainId == Addresses.BASE, "susds: Base mainnet only");
        require(address(meta.usdc()) == Addresses.USDC, "susds: core usdc");
        uint256 maxPremiumBps = resolveSusdsMaxPremiumBps(toml);
        uint256 atPar = AYC_PAR_PROBE * SUSDS_WEI_PER_USDC_UNIT;
        uint256 minOut = (atPar * SUSDS_BPS) / (SUSDS_BPS + maxPremiumBps);
        require(
            IPSM3(Addresses.PSM3).previewSwapExactIn(Addresses.USDC, Addresses.SUSDS, AYC_PAR_PROBE) >= minOut,
            "susds_max_premium_bps: below the live premium"
        );
        return new SusdsAdapter(address(meta), Addresses.USDC, Addresses.SUSDS, Addresses.PSM3, maxPremiumBps);
    }

    /// @notice The venue behind a deployed AYC adapter: the key of its gas and listing rows. An ERC-4626 adapter
    /// answers with its vault, which must be the chain's default or an approved venue (`resolveAycVenue`). An
    /// adapter with no vault must be a `SusdsAdapter`, whose venue is sUSDS.
    /// @dev A `SusdsAdapter` is told by what it custodies: it gives PSM3 an unlimited approval of USDC and of sUSDS.
    /// USDC lowers even a maximum allowance as it is spent, so the test is that more than half of the maximum is
    /// left. The core checks the adapter's core, asset and synchrony at listing. An adapter that has neither shape
    /// is refused.
    function listedVenue(string memory toml, uint256 chainId, address adapter) internal view returns (address) {
        (bool ok, bytes memory ret) = adapter.staticcall(abi.encodeWithSignature("vault()"));
        if (ok && ret.length == 32) return resolveAycVenue(toml, chainId, abi.decode(ret, (address)));
        require(chainId == Addresses.BASE, "adapter: no vault and not sUSDS on this chain");
        require(
            IERC20(Addresses.USDC).allowance(adapter, Addresses.PSM3) > SUSDS_ALLOWANCE_FLOOR
                && IERC20(Addresses.SUSDS).allowance(adapter, Addresses.PSM3) > SUSDS_ALLOWANCE_FLOOR,
            "adapter: no vault and not an sUSDS adapter"
        );
        return Addresses.SUSDS;
    }

    /// @notice The admission parameters the Curator lists the deployed `adapter` with: the venue's config values,
    /// with the exposure cap held to what the core will accept now.
    /// @dev The first listing in the core's life skips the ramp and takes the configured cap as it is. Every later
    /// listing is refused above `[ayc.ramp].initial_bps` of the core's AUM, where AUM is idle USDC plus the priced
    /// AYC total, rounded down as the core rounds it. So from the second listing on, the cap is the smaller of the
    /// configured cap and that bound, read from the core at this block. It is not a value anyone sets, and the core
    /// re-checks it when the batch runs: a delayed Curator's execute batch lands later, and refuses if AUM fell.
    /// sUSDS is listed second: its proposal is refused while no venue is listed, because the first listing would take
    /// the ramp exemption at the full cap and put sUSDS first in the payment order. A deployed sUSDS adapter whose
    /// premium bound differs from `[ayc].susds_max_premium_bps` is refused, since the listing would accept it.
    function listingParams(MetaVifi meta, string memory toml, uint256 chainId, address adapter)
        internal
        view
        returns (DataTypes.AdmissionParams memory params)
    {
        address venue = listedVenue(toml, chainId, adapter);
        params = resolveAdmissionParams(toml, chainId, venue);
        uint256 listed = meta.adapterCount();
        if (venue == Addresses.SUSDS) {
            require(listed != 0, "sUSDS lists second: list Morpho Prime first");
            require(
                SusdsAdapter(adapter).maxPremiumBps() == resolveSusdsMaxPremiumBps(toml),
                "adapter: premium bound differs from config"
            );
        }
        if (listed != 0) params.exposureCap = Math.min(params.exposureCap, rampCap(meta, toml));
    }

    /// @notice The largest exposure cap the core admits for a listing after the first, USDC 6 dp: `initial_bps` of
    /// the core's AUM, rounded down. The same two reads and the same rounding as the core's own check.
    function rampCap(MetaVifi meta, string memory toml) internal view returns (uint256) {
        (uint256 aycTotal,,) = meta.aycStatus();
        return Math.mulDiv(meta.usdc().balanceOf(address(meta)) + aycTotal, resolveRamp(toml).initialBps, 10_000);
    }

    /// @notice The Curator's listing of one AYC venue, as one call for one Safe transaction.
    /// @dev No re-point: `maxGainBps`, `maxGainRateBps`, `maxAge` and `freezeWindow` are fixed at listing, and a venue
    /// leaves only through `delistAdapterCall`. `exposureCap` moves only through `stepAdapterCap`,
    /// inside the ramp. The first listing in the core's life skips the ramp's initial bound, so give
    /// it its intended cap.
    function listAdapterCall(MetaVifi meta, BaseAYCAdapter a, DataTypes.AdmissionParams memory params)
        internal
        pure
        returns (SafeBatch.Call[] memory calls)
    {
        calls = new SafeBatch.Call[](1);
        calls[0] = SafeBatch.Call({
            to: address(meta), value: 0, data: abi.encodeCall(IAYCRegistry.listAdapter, (address(a), params))
        });
    }

    /// @notice The Curator's removal of one fully unwound AYC venue, as one call for one Safe transaction.
    /// @dev The core refuses a venue with principal, a watermark, value, or an unreadable valuation.
    function delistAdapterCall(MetaVifi meta, address venue) internal pure returns (SafeBatch.Call[] memory calls) {
        calls = new SafeBatch.Call[](1);
        calls[0] =
            SafeBatch.Call({to: address(meta), value: 0, data: abi.encodeCall(IAYCRegistry.delistAdapter, (venue))});
    }

    /// @notice The Curator's move of one listed AYC venue's exposure cap and gas caps, as one call for one Safe
    /// transaction.
    /// @dev Pass `AYC_KEEP_EXPOSURE_CAP` as `newCap` to leave the exposure cap, and zero as a gas cap to leave
    /// that gas cap. A cut always passes. A raise must fit the ramp, a gas cap never falls, and the venue set must
    /// still fit one transaction, so the proposal simulates it first.
    function stepAdapterCapCall(MetaVifi meta, address venue, uint256 newCap, uint256 readGas, uint256 writeGas)
        internal
        pure
        returns (SafeBatch.Call[] memory calls)
    {
        calls = new SafeBatch.Call[](1);
        calls[0] = SafeBatch.Call({
            to: address(meta),
            value: 0,
            data: abi.encodeCall(IAYCRegistry.stepAdapterCap, (venue, newCap, readGas, writeGas))
        });
    }

    /// @notice The Curator's move of one live currency's theta floor, as one call for one Safe transaction.
    /// @dev The floor is a WAD fraction of the currency's genesis invariant and must sit inside the core's band
    /// (`[termination]` `theta_min_floor` to `theta_min_ceiling`). The core refuses an unknown or terminated
    /// currency and a floor outside the band, so the proposal simulates the call first.
    function setThetaMinCall(MetaVifi meta, bytes32 id, uint256 thetaMin)
        internal
        pure
        returns (SafeBatch.Call[] memory calls)
    {
        calls = new SafeBatch.Call[](1);
        calls[0] = SafeBatch.Call({
            to: address(meta), value: 0, data: abi.encodeCall(ITerminator.setThetaMin, (id, thetaMin))
        });
    }

    /// @notice The Curator's change of one live currency's fee split, as one call for one Safe transaction.
    /// @dev `alphaBps` is the vault's share of the fee in bps, at most 10_000, and the Guarantors' rent takes the
    /// rest. The core refuses an unknown or terminated currency and a value above the cap, so the proposal
    /// simulates the call first.
    function setAlphaBpsCall(MetaVifi meta, bytes32 id, uint256 alphaBps)
        internal
        pure
        returns (SafeBatch.Call[] memory calls)
    {
        calls = new SafeBatch.Call[](1);
        calls[0] =
            SafeBatch.Call({to: address(meta), value: 0, data: abi.encodeCall(IRent.setAlphaBps, (id, alphaBps))});
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Currency ( a VFE )                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The CREATE2 address `deployer` produces for `salt` over initcode whose hash is
    /// `initcodeHash`: `HookMiner.computeAddress` with the hash taken once, outside the mine loop.
    /// @dev Hashing a hook's ~11 KB initcode on every candidate salt cost a few thousand gas per
    /// try, so a long search inside a test (several mines in one fixture) exhausted the block gas
    /// limit. The address is the same formula; only where the hash is taken moved.
    /// @dev IT HASHES IN PLACE AT THE FREE POINTER AND ALLOCATES NOTHING (OpenZeppelin `Create2`'s
    /// layout). An `abi.encodePacked` per candidate grows memory by a word or three per salt, and
    /// memory's quadratic price made a long walk run out of gas in the optimizer-off build
    /// `forge coverage` compiles, where the walk length moves with every source file a hook's
    /// metadata hashes.
    function _create2Address(address deployer, uint256 salt, bytes32 initcodeHash) private pure returns (address hook) {
        assembly ("memory-safe") {
            let ptr := mload(0x40)
            mstore(add(ptr, 0x40), initcodeHash)
            mstore(add(ptr, 0x20), salt)
            mstore(ptr, deployer)
            mstore8(add(ptr, 0x0b), 0xff)
            hook := and(keccak256(add(ptr, 0x0b), 0x55), 0xffffffffffffffffffffffffffffffffffffffff)
        }
    }

    /// @notice Searches for a CREATE2 salt at which `ssAMMHook(core)`, the ssAMM's logic, lands on an address
    /// whose bottom 14 bits are exactly `SSAMM_HOOK_FLAGS`.
    /// @dev A v4 hook's permissions ARE its address bits, and `BaseHook`'s constructor checks them where the
    /// logic is built. `deployer` is whoever really sends the create: `Addresses.CREATE2_PROXY` inside a
    /// broadcast, the caller itself otherwise. The logic is mined once per core.
    function minessAMMLogic(address deployer, address core, uint256 startSalt)
        internal
        view
        returns (address logic, uint256 salt)
    {
        bytes32 initcodeHash = keccak256(abi.encodePacked(type(ssAMMHook).creationCode, abi.encode(core)));
        for (uint256 i = 0; i < HOOK_MINE_LIMIT; i++) {
            salt = startSalt + i;
            logic = _create2Address(deployer, salt, initcodeHash);
            if (uint160(logic) & Hooks.ALL_HOOK_MASK == SSAMM_HOOK_FLAGS && logic.code.length == 0) {
                return (logic, salt);
            }
        }
        revert("no hook salt in HOOK_MINE_LIMIT");
    }

    /// @notice Deploys the ssAMM's logic at a salt `minessAMMLogic` found against the caller.
    function ssammLogic(address core, bytes32 salt) internal returns (ssAMMHook) {
        return new ssAMMHook{salt: salt}(core);
    }

    /// @notice Deploys the ssAMM's logic through `Addresses.CREATE2_PROXY` at a salt mined against it.
    /// @dev The broadcast path. It calls the proxy directly because forge 1.8.1 records a salted
    /// `new` in a broadcast as a plain CREATE from the signer: the salt is lost and the hook lands
    /// off its mined address (`HookAddressNotValid`). The proxy takes the salt, then the initcode,
    /// and returns the new address.
    function ssammLogicViaProxy(address core, bytes32 salt) internal returns (ssAMMHook) {
        return ssAMMHook(_deployOrReuse(abi.encodePacked(type(ssAMMHook).creationCode, abi.encode(core)), salt));
    }

    /// @notice The beacon of the ssAMM hooks, holding `logic` as their first code.
    /// @dev The beacon's constructor refuses logic of another kind, core or permission bits.
    function ssammHookBeacon(address core, address logic) internal returns (HookBeacon) {
        return new HookBeacon(core, DataTypes.UpgradeKind.ssAMMHook, SSAMM_HOOK_FLAGS, logic);
    }

    /// @dev Genesis's ssAMM logic, mined through the CREATE2 proxy, behind a beacon of its own.
    function _genesisSsammBeacon(address core) private returns (HookBeacon) {
        (, uint256 salt) = minessAMMLogic(Addresses.CREATE2_PROXY, core, 0);
        return ssammHookBeacon(core, address(ssammLogicViaProxy(core, bytes32(salt))));
    }

    /// @notice The ssAMM beacon the core's live factory admits hooks from.
    function ssammBeaconOf(MetaVifi _metaVifi) internal view returns (HookBeacon) {
        return HookBeacon(ViFiFactory(_metaVifi.factory()).ssammBeacon());
    }

    /// @notice The config a ssAMM proxy is initialized with: the amplification and the commitment lock.
    function ssammConfig(uint256 a, uint256 tau) internal pure returns (bytes memory) {
        return abi.encode(a, tau);
    }

    /// @notice Where the mine of a currency's hook proxies starts, so that two currencies with the same
    /// parameters do not meet at one proxy.
    /// @dev Halved, so the search cannot run past the largest salt.
    function hookStartSalt(string memory currencyName) internal pure returns (uint256) {
        return uint256(keccak256(bytes(currencyName))) >> 1;
    }

    /// @notice Searches from `startSalt` for a salt at which `beacon`'s proxy for `a` and `tau` has the
    /// ssAMM's permission bits and can still be bound to a currency.
    /// @dev Every currency needs its own proxy, since `BaseCustomAccounting` binds ONE `PoolKey` one-shot.
    /// The address depends on the beacon, the salt, `a` and `tau`. A proxy already there is accepted while it
    /// is unbound and holds `a` and `tau`: anyone may have the beacon deploy it first. One deployed while the
    /// beacon ran another logic keeps what that logic stored, so it is passed over when the two differ.
    /// @dev IT DOES NOT CALL `HookMiner.find`, and that is measured rather than preferred.
    /// `find` restarts at salt 0 every call (`HookMiner.sol:32`), so mining the k-th hook of the SAME `a`
    /// rescans the k-1 salts it already used: one bit in 2^14 matches, the k-th mine costs ~k*16384
    /// iterations, and `MAX_LOOP` is 160_444 (`:14`) — a hard wall at k = 9 that
    /// `Genesis.t.sol`'s ordering probe, which constructs up to 16 currencies at one `a` in
    /// a single test, really does hit. `startSalt` is what makes the cost linear: a caller
    /// mining repeatedly passes back where the last match left off.
    function minessAMMHook(HookBeacon beacon, uint256 a, uint256 tau, uint256 startSalt)
        internal
        view
        returns (address hook, uint256 salt)
    {
        bytes32 initcodeHash = hookProxyInitCodeHash(address(beacon), ssammConfig(a, tau));
        for (uint256 i = 0; i < HOOK_MINE_LIMIT; i++) {
            salt = startSalt + i;
            hook = _create2Address(address(beacon), salt, initcodeHash);
            if (uint160(hook) & Hooks.ALL_HOOK_MASK == SSAMM_HOOK_FLAGS) {
                if (!beacon.isProxy(hook) || _isFreshProxy(ssAMMHook(hook), a, tau)) return (hook, salt);
            }
        }
        revert("no hook salt in HOOK_MINE_LIMIT");
    }

    /// @dev Whether a deployed proxy can still open a currency with `a` and `tau`.
    function _isFreshProxy(ssAMMHook hook, uint256 a, uint256 tau) private view returns (bool) {
        return hook.currencyId() == bytes32(0) && _holdsParams(hook, a, tau);
    }

    /// @dev Whether the proxy's own storage holds `a` and `tau`.
    function _holdsParams(ssAMMHook hook, uint256 a, uint256 tau) private view returns (bool) {
        return hook.amplification() == a && hook.commitmentLock() == tau;
    }

    /// @notice Has `beacon` deploy the ssAMM proxy at a salt `minessAMMHook` found, or return it if it is there.
    /// @dev Refuses a proxy that is already bound: it serves that currency's pool alone, so reusing its salt for
    /// a second currency would hand the caller a hook they can never bind.
    function ssammHook(HookBeacon beacon, uint256 a, uint256 tau, bytes32 salt) internal returns (ssAMMHook hook) {
        hook = ssAMMHook(beacon.deploy(salt, ssammConfig(a, tau)));
        require(hook.currencyId() == bytes32(0) && address(hook.poolKey().hooks) == address(0), "hook already bound");
    }

    /// @notice `minessAMMLogic` for `VARQHook(core)`, the VARQ pool's logic.
    function mineVARQLogic(address deployer, address core, uint256 startSalt)
        internal
        view
        returns (address logic, uint256 salt)
    {
        bytes32 initcodeHash = keccak256(abi.encodePacked(type(VARQHook).creationCode, abi.encode(core)));
        for (uint256 i = 0; i < HOOK_MINE_LIMIT; i++) {
            salt = startSalt + i;
            logic = _create2Address(deployer, salt, initcodeHash);
            if (uint160(logic) & Hooks.ALL_HOOK_MASK == VARQ_HOOK_FLAGS && logic.code.length == 0) {
                return (logic, salt);
            }
        }
        revert("no hook salt in HOOK_MINE_LIMIT");
    }

    /// @notice Deploys the VARQ logic at a salt `mineVARQLogic` found against the caller.
    function varqLogic(address core, bytes32 salt) internal returns (VARQHook) {
        return new VARQHook{salt: salt}(core);
    }

    /// @notice Deploys the VARQ logic through `Addresses.CREATE2_PROXY` at a salt mined against it, for
    /// `ssammLogicViaProxy`'s reason.
    function varqLogicViaProxy(address core, bytes32 salt) internal returns (VARQHook) {
        return VARQHook(_deployOrReuse(abi.encodePacked(type(VARQHook).creationCode, abi.encode(core)), salt));
    }

    /// @notice The beacon of the VARQ hooks, holding `logic` as their first code.
    /// @dev The beacon's constructor refuses logic of another kind, core or permission bits.
    function varqHookBeacon(address core, address logic) internal returns (HookBeacon) {
        return new HookBeacon(core, DataTypes.UpgradeKind.VARQHook, VARQ_HOOK_FLAGS, logic);
    }

    /// @dev Genesis's VARQ logic, mined through the CREATE2 proxy, behind a beacon of its own.
    function _genesisVarqBeacon(address core) private returns (HookBeacon) {
        (, uint256 salt) = mineVARQLogic(Addresses.CREATE2_PROXY, core, 0);
        return varqHookBeacon(core, address(varqLogicViaProxy(core, bytes32(salt))));
    }

    /// @notice The VARQ beacon the core's live factory admits hooks from.
    function varqBeaconOf(MetaVifi _metaVifi) internal view returns (HookBeacon) {
        return HookBeacon(ViFiFactory(_metaVifi.factory()).varqBeacon());
    }

    /// @notice Searches from `startSalt` for a salt at which `beacon`'s VARQ proxy has the VARQ permission bits
    /// and can still be bound to a currency.
    /// @dev Every currency needs its own proxy, since a hook binds one pool. A VARQ hook has no parameters, so
    /// the address depends on the beacon and the salt alone, and a proxy already there is accepted while it is
    /// unbound: anyone may have the beacon deploy it first.
    function mineVARQHook(HookBeacon beacon, uint256 startSalt) internal view returns (address hook, uint256 salt) {
        bytes32 initcodeHash = hookProxyInitCodeHash(address(beacon), "");
        for (uint256 i = 0; i < HOOK_MINE_LIMIT; i++) {
            salt = startSalt + i;
            hook = _create2Address(address(beacon), salt, initcodeHash);
            if (uint160(hook) & Hooks.ALL_HOOK_MASK == VARQ_HOOK_FLAGS) {
                if (!beacon.isProxy(hook) || VARQHook(hook).currencyId() == bytes32(0)) return (hook, salt);
            }
        }
        revert("no hook salt in HOOK_MINE_LIMIT");
    }

    /// @notice Has `beacon` deploy the VARQ proxy at a salt `mineVARQHook` found, or return it if it is there.
    /// @dev Refuses a proxy that is already bound, as `ssammHook` does.
    function varqHook(HookBeacon beacon, bytes32 salt) internal returns (VARQHook hook) {
        hook = VARQHook(beacon.deploy(salt, ""));
        require(hook.currencyId() == bytes32(0) && address(hook.poolKey().hooks) == address(0), "hook already bound");
    }

    /// @notice `minessAMMLogic` for `vpAMMHook(core)`, the logic behind the vpAMM door.
    function minevpAMMLogic(address deployer, address core, uint256 startSalt)
        internal
        view
        returns (address logic, uint256 salt)
    {
        bytes32 initcodeHash = keccak256(abi.encodePacked(type(vpAMMHook).creationCode, abi.encode(core)));
        for (uint256 i = 0; i < HOOK_MINE_LIMIT; i++) {
            salt = startSalt + i;
            logic = _create2Address(deployer, salt, initcodeHash);
            if (uint160(logic) & Hooks.ALL_HOOK_MASK == VPAMM_HOOK_FLAGS && logic.code.length == 0) {
                return (logic, salt);
            }
        }
        revert("no hook salt in HOOK_MINE_LIMIT");
    }

    /// @notice Deploys the vpAMM logic through `Addresses.CREATE2_PROXY` at a salt mined against it, for
    /// `ssammLogicViaProxy`'s reason.
    function vpammLogicViaProxy(address core, bytes32 salt) internal returns (vpAMMHook) {
        return vpAMMHook(_deployOrReuse(abi.encodePacked(type(vpAMMHook).creationCode, abi.encode(core)), salt));
    }

    /// @notice The beacon of the vpAMM door, holding `logic` as its first code.
    /// @dev The beacon's constructor refuses logic of another kind, core or permission bits.
    function vpammHookBeacon(address core, address logic) internal returns (HookBeacon) {
        return new HookBeacon(core, DataTypes.UpgradeKind.vpAMMHook, VPAMM_HOOK_FLAGS, logic);
    }

    /// @dev Genesis's vpAMM logic, mined through the CREATE2 proxy, behind a beacon of its own.
    function _genesisVpammBeacon(address core) private returns (HookBeacon) {
        (, uint256 salt) = minevpAMMLogic(Addresses.CREATE2_PROXY, core, 0);
        return vpammHookBeacon(core, address(vpammLogicViaProxy(core, bytes32(salt))));
    }

    /// @notice Searches from `startSalt` for a salt at which `beacon`'s vpAMM proxy has the vpAMM permission
    /// bits.
    /// @dev A vpAMM hook has no parameters and no pool can name it before the core's factory is set, so the
    /// address depends on the beacon and the salt alone, and a proxy already there is as good as a new one:
    /// anyone may have the beacon deploy it first. One proxy serves every currency.
    function minevpAMMHook(HookBeacon beacon, uint256 startSalt) internal pure returns (address hook, uint256 salt) {
        bytes32 initcodeHash = hookProxyInitCodeHash(address(beacon), "");
        for (uint256 i = 0; i < HOOK_MINE_LIMIT; i++) {
            salt = startSalt + i;
            hook = _create2Address(address(beacon), salt, initcodeHash);
            if (uint160(hook) & Hooks.ALL_HOOK_MASK == VPAMM_HOOK_FLAGS) return (hook, salt);
        }
        revert("no hook salt in HOOK_MINE_LIMIT");
    }

    /// @notice Has `beacon` deploy the vpAMM door at a salt `minevpAMMHook` found, or return it if it is there.
    function vpammHook(HookBeacon beacon, bytes32 salt) internal returns (vpAMMHook) {
        return vpAMMHook(beacon.deploy(salt, ""));
    }

    /// @notice Deploy through the canonical CREATE2 proxy, or reuse what is already there.
    /// @dev Anyone who sees this call's calldata in the mempool can copy it and land
    /// at the mined address first. CREATE2 ties an address to `(deployer, salt, initcode)`, so
    /// code already sitting at the exact address this salt and initcode produce can only have
    /// gotten there by that same salt and initcode: it is byte-identical to what this call would
    /// have deployed, not merely a claim to be. A front-run therefore griefs nothing, PROVIDED
    /// the caller passes back the SAME salt a front-run attempt failed with, rather than mining
    /// a fresh one: the mine functions skip any salt whose address already has code, which is
    /// correct when searching for a NEW, never-used address but wrong for a retry, since it
    /// walks straight past the front-runner's address instead of reusing it. The deploy scripts'
    /// own retry inputs are what makes that choice, not this function.
    function _deployOrReuse(bytes memory initcode, bytes32 salt) private returns (address deployed) {
        address expected = _create2Address(Addresses.CREATE2_PROXY, uint256(salt), keccak256(initcode));
        if (expected.code.length != 0) return expected;
        (bool ok, bytes memory ret) = Addresses.CREATE2_PROXY.call(abi.encodePacked(salt, initcode));
        require(ok && ret.length == 20, "create2 proxy");
        deployed = address(bytes20(ret));
    }

    /// @dev The PoolManager a hook binds, refused on a chain with none: a hook mined against
    /// the zero address would deploy clean and fail only at the pool's initialization.
    function _poolManager() private view returns (address pm) {
        pm = networkConfig(block.chainid).poolManager;
        require(pm != address(0), "poolmanager");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Oracle deployment                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @notice The governance seed the admission batch registers: genesis rate and guard. No request JSON.
    function resolveZkOracle(string memory toml) internal view returns (ZkOracleParams memory p) {
        p.currencyId = _currencyId(toml);
        p.genesisRate = _tolerantUint(toml, ".zk_oracle.genesis_rate");
        // The gate refuses a genesis rate outside these bounds at registration, so refuse it before broadcast.
        require(p.genesisRate > ORACLE_RATE_FLOOR && p.genesisRate < ORACLE_RATE_CEILING, "genesis_rate range");
        p.guard = DataTypes.OracleGuardParams({
            bandBps: SafeCast.toUint64(_tolerantUint(toml, ".zk_oracle.band_bps")),
            moveBudgetBps: SafeCast.toUint64(_tolerantUint(toml, ".zk_oracle.move_budget_bps")),
            tauO: SafeCast.toUint64(_tolerantUint(toml, ".zk_oracle.tau_o")),
            tauM: SafeCast.toUint64(_tolerantUint(toml, ".zk_oracle.tau_m")),
            tauStale: SafeCast.toUint64(_tolerantUint(toml, ".zk_oracle.tau_stale"))
        });
        // A spent move budget refuses every moving print until the window ends. This bound keeps that
        // wait, plus the age a print may have and the delay before an accepted print goes live, inside
        // tauStale for a window that starts under these values. A window already open at a retune keeps
        // its old end.
        uint256 longestFreshGap = uint256(p.guard.tauM) + p.guard.tauO + ORACLE_ACTIVATION_DELAY;
        require(longestFreshGap <= p.guard.tauStale, "oracle timing");
    }

    /// @notice The proof request the admission batch (and a later `bind-proof-request` rebind) binds, from the currency file.
    /// @dev The verifier is this chain's official Reclaim deployment; the prefix and request are the
    /// currency file's. The request is checked here, before broadcast, because `OracleZk` only
    /// stores its hash.
    function resolveProofRequest(string memory toml)
        internal
        view
        returns (bytes32 currencyId, DataTypes.RateProofRequestParams memory request)
    {
        currencyId = _currencyId(toml);
        request.verifier = Addresses.reclaimVerifier();
        request.trustedUrlPrefix = toml.readString(".zk_oracle.trusted_url_prefix");
        require(ReclaimProofUtils.validUrlPrefix(request.trustedUrlPrefix), "trusted_url_prefix");
        string memory parameters = toml.readString(".zk_oracle.request_parameters");
        // Every shipped file leaves it empty until the feeder exists; say so by name.
        require(bytes(parameters).length != 0, "request_parameters empty");
        require(
            ReclaimProofUtils.startsWith(
                ReclaimProofUtils.extractTopLevelStringField(parameters, "url"), request.trustedUrlPrefix
            ),
            "request url"
        );
        // POST is as safe as GET here: the bound hash covers the method and the body too.
        bytes32 method = keccak256(bytes(ReclaimProofUtils.extractTopLevelStringField(parameters, "method")));
        require(method == keccak256("GET") || method == keccak256("POST"), "request method");
        require(ReclaimProofUtils.hasRateExtraction(parameters), "rate extraction");
        // A source without an observation date cannot be told from a stalled one, so the draft is refused.
        require(ReclaimProofUtils.hasNamedCapture(parameters, "date"), "date extraction");
        request.parametersHash = keccak256(bytes(parameters));
        request.dateFormat = _sourceDateFormat(toml);
        require(StdConstants.VM.keyExistsToml(toml, ".zk_oracle.max_source_age"), "max_source_age");
        uint256 maxSourceAge = _tolerantUint(toml, ".zk_oracle.max_source_age");
        require(maxSourceAge >= ORACLE_MIN_SOURCE_AGE && maxSourceAge <= ORACLE_TAU_STALE_MAX, "max_source_age");
        // forge-lint: disable-next-line(unsafe-typecast) , the require above caps the age at a uint64 constant
        request.maxSourceAge = uint64(maxSourceAge);
    }

    function _sourceDateFormat(string memory toml) private view returns (DataTypes.SourceDateFormat) {
        require(StdConstants.VM.keyExistsToml(toml, ".zk_oracle.date_format"), "date_format");
        bytes32 name = keccak256(bytes(toml.readString(".zk_oracle.date_format")));
        if (name == keccak256("month_name")) return DataTypes.SourceDateFormat.MonthNameDayYear;
        require(name == keccak256("iso"), "date_format");
        return DataTypes.SourceDateFormat.IsoDate;
    }

    function _currencyId(string memory toml) private pure returns (bytes32) {
        string memory currencyName = toml.readString(".currency.currency_name");
        require(bytes(currencyName).length != 0, "currency_name");
        return keccak256(bytes(currencyName));
    }

    /// @notice The chain's one OracleGate behind its ERC-1967 proxy. Its initialize creates the chain's one
    /// OracleZk proxy.
    /// @dev The gate asks `core_`'s governance on every Curator call, and `core_`'s upgrader upgrades both.
    function oracleGate(address core_) internal returns (OracleGate) {
        address zkLogic = address(new OracleZk(core_));
        address gateLogic = address(new OracleGate(core_));
        return OracleGate(address(new ERC1967Proxy(gateLogic, abi.encodeCall(IOracleGate.initialize, (zkLogic)))));
    }

    /// @notice The Curator's `registerCurrency` call admitting one currency at its genesis rate.
    function registerOracle(OracleGate gate, ZkOracleParams memory p) internal {
        gate.registerCurrency(p.currencyId, p.genesisRate, p.guard);
    }

    /// @notice The Curator's one-shot `bindProofRequest` call. Later prints must carry a proof from it.
    function bindProofRequest(OracleGate gate, bytes32 currencyId, DataTypes.RateProofRequestParams memory request)
        internal
    {
        gate.bindProofRequest(currencyId, request);
    }

    /// @dev Admin binds currency admission, source binding, every guard setter and the re-anchor to the
    /// Curator, and the re-anchor approval to the Guardian, once per chain. The re-anchor stays with the
    /// Curator and reverts without the Guardian's approval, so neither role moves the rate beyond the band
    /// alone.
    function bindOracleGate(VifiGovernance gov, address gate) internal {
        bytes4[] memory curated = new bytes4[](9);
        curated[0] = IOracleGate.registerCurrency.selector;
        curated[1] = IOracleGate.bindProofRequest.selector;
        curated[2] = IOracleGate.setGuard.selector;
        curated[3] = IOracleGate.setBandBps.selector;
        curated[4] = IOracleGate.setMoveBudgetBps.selector;
        curated[5] = IOracleGate.setTauO.selector;
        curated[6] = IOracleGate.setTauM.selector;
        curated[7] = IOracleGate.setTauStale.selector;
        curated[8] = IOracleGate.resetAnchor.selector;
        gov.setTargetFunctionRole(gate, curated, gov.CURATOR_ROLE());
        bytes4[] memory guarded = new bytes4[](1);
        guarded[0] = IOracleGate.approveAnchorReset.selector;
        gov.setTargetFunctionRole(gate, guarded, gov.GUARDIAN_ROLE());
    }

    /// @dev A currency may be created only once the pinned gate has a fresh rate and a bound proof request.
    function currencyRateSource(string memory toml, MetaVifi _metaVifi) internal view returns (IRateSource source) {
        OracleGate gate = _factoryOracleGate(_metaVifi);
        bytes32 id = _currencyId(toml);
        require(gate.rate(id) != 0, "oracle registration");
        require(!gate.isStale(id), "oracle stale at admission");
        require(gate.isBound(id), "oracle proof request unbound");
        return IRateSource(address(gate));
    }

    function _factoryOracleGate(MetaVifi _metaVifi) private view returns (OracleGate) {
        address boundFactory = _metaVifi.factory();
        require(boundFactory.code.length != 0, "factory");
        return OracleGate(ViFiFactory(boundFactory).oracleGate());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*          Role delays ( Owner and Admin batches )           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The Owner's call that sets the Curator's execution delay on the live role, or an empty batch
    /// when the role already carries or is already heading to `delay`.
    /// @dev Genesis grants every role with delay zero, so this is the first place a delay is written. The
    /// call is `grantRole` for the member the Curator Safe already is: an increase applies at once and a cut
    /// applies after the difference, as OpenZeppelin does for an existing member. The Owner administers the
    /// Curator role, so the Owner Safe sends it. `VifiGovernance` refuses a delay above its cap by name.
    function curatorDelayCalls(VifiGovernance gov, address curator, uint32 delay)
        internal
        view
        returns (SafeBatch.Call[] memory calls)
    {
        uint64 role = gov.CURATOR_ROLE();
        (uint48 since, uint32 current, uint32 pending, uint48 effect) = gov.getAccess(role, curator);
        require(since != 0, "curator does not hold the role");
        uint32 heading = effect > block.timestamp ? pending : current;
        if (heading == delay) return new SafeBatch.Call[](0);
        calls = new SafeBatch.Call[](1);
        calls[0] = SafeBatch.Call({
            to: address(gov), value: 0, data: abi.encodeCall(IAccessManager.grantRole, (role, curator, delay))
        });
    }

    /// @notice The Admin's calls that set the role grant delay of each of the five roles to `delay`, leaving out a
    /// role that already reads `delay`.
    /// @dev `setGrantDelay` is an Admin door, not the Owner's. A change applies after the longer of five days
    /// (OpenZeppelin's minimum setback) and the size of a cut, and the live read shows only the value in
    /// force. To count a pending change, a caller reads at a time past `grantDelayWait`, as
    /// `ProposeSetRoleDelays` does by warping first.
    function grantDelayCalls(VifiGovernance gov, uint32 delay) internal view returns (SafeBatch.Call[] memory calls) {
        uint64[5] memory roles = _grantDelayRoles(gov);
        SafeBatch.Call[] memory all = new SafeBatch.Call[](roles.length);
        uint256 count;
        for (uint256 i = 0; i < roles.length; i++) {
            if (gov.getRoleGrantDelay(roles[i]) == delay) continue;
            all[count++] = SafeBatch.Call({
                to: address(gov), value: 0, data: abi.encodeCall(IAccessManager.setGrantDelay, (roles[i], delay))
            });
        }
        calls = new SafeBatch.Call[](count);
        for (uint256 i = 0; i < count; i++) {
            calls[i] = all[i];
        }
    }

    /// @notice A wait after which every role grant delay change made so far, and any one an Admin call makes now,
    /// has taken effect.
    /// @dev OpenZeppelin applies a change after the longer of `minSetback()` and the amount of a cut from the
    /// value in force. A change still pending was made while the value now in force was already in force, so
    /// no pending setback is longer than the larger of `minSetback()` and the largest value in force today.
    function grantDelayWait(VifiGovernance gov) internal view returns (uint256 wait) {
        wait = gov.minSetback();
        uint64[5] memory roles = _grantDelayRoles(gov);
        for (uint256 i = 0; i < roles.length; i++) {
            wait = Math.max(wait, gov.getRoleGrantDelay(roles[i]));
        }
    }

    /// @dev The five roles that carry a role grant delay.
    function _grantDelayRoles(VifiGovernance gov) private view returns (uint64[5] memory roles) {
        roles = [gov.ADMIN_ROLE(), gov.OWNER_ROLE(), gov.CURATOR_ROLE(), gov.ALLOCATOR_ROLE(), gov.GUARDIAN_ROLE()];
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*            Currency admission ( Curator batch )            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Check every call and return the delay used by this batch.
    function curatorDelay(VifiGovernance gov, address curator, SafeBatch.Call[] memory calls)
        internal
        view
        returns (uint32 delay)
    {
        require(calls.length != 0, "empty curator batch");
        for (uint256 i = 0; i < calls.length; i++) {
            bytes4 selector = bytes4(calls[i].data);
            (bool immediate, uint32 callDelay) = gov.canCall(curator, calls[i].to, selector);
            require(immediate || callDelay > 0, "curator has no permission");
            if (i == 0) delay = callDelay;
            else require(callDelay == delay, "mixed curator delays");
        }
    }

    /// @notice The Curator's admission of one currency, as three calls for one Safe transaction:
    /// admit it to the gate at its genesis rate, bind its proof request, create it.
    /// @dev ONE TRANSACTION, SO NO STALENESS RACE AND AN EXACT SEED. Registration starts the gate's
    /// staleness clock and the factory's freshness check reads it in the same block; no proof can
    /// publish before the request is bound, so `createCurrency` reads `genesis_rate`, which is what
    /// `seedAmountAtGenesis` priced the Issuer's permit at.
    /// @dev `permit` is the Issuer's signed consent to seed exactly `p`, from
    /// `sign-issuer-permit`. It rides in the batch's calldata, which is harmless: only the
    /// Curator-gated `createCurrency` can redeem it, for `p`, once.
    function admissionCalls(
        OracleGate gate,
        VifiKeeper keeper_,
        ZkOracleParams memory oracle,
        DataTypes.RateProofRequestParams memory request,
        ViFiFactory.CurrencyParams memory p,
        VifiKeeper.IssuerPermit memory permit
    ) internal pure returns (SafeBatch.Call[] memory calls) {
        calls = new SafeBatch.Call[](3);
        calls[0] = SafeBatch.Call({
            to: address(gate),
            value: 0,
            data: abi.encodeCall(IOracleGate.registerCurrency, (oracle.currencyId, oracle.genesisRate, oracle.guard))
        });
        calls[1] = SafeBatch.Call({
            to: address(gate),
            value: 0,
            data: abi.encodeCall(IOracleGate.bindProofRequest, (oracle.currencyId, request))
        });
        calls[2] = SafeBatch.Call({
            to: address(keeper_), value: 0, data: abi.encodeCall(VifiKeeper.createCurrency, (p, permit))
        });
    }

    /// @notice The Curator's rebind of a registered currency's proof request, for when its source
    /// changes its API. A later bind replaces the earlier one (`IOracleGate.bindProofRequest`).
    function proofRequestCall(OracleGate gate, bytes32 currencyId, DataTypes.RateProofRequestParams memory request)
        internal
        pure
        returns (SafeBatch.Call[] memory calls)
    {
        calls = new SafeBatch.Call[](1);
        calls[0] = SafeBatch.Call({
            to: address(gate), value: 0, data: abi.encodeCall(IOracleGate.bindProofRequest, (currencyId, request))
        });
    }

    /// @notice Builds the Curator call to apply the configured guard to a registered currency.
    function oracleGuardCall(OracleGate gate, string memory toml)
        internal
        view
        returns (SafeBatch.Call[] memory calls)
    {
        ZkOracleParams memory p = resolveZkOracle(toml);
        require(gate.rate(p.currencyId) != 0, "oracle registration");
        calls = new SafeBatch.Call[](1);
        calls[0] = SafeBatch.Call({
            to: address(gate), value: 0, data: abi.encodeCall(IOracleGate.setGuard, (p.currencyId, p.guard))
        });
    }

    /// @notice Calls that the Curator Safe uses to schedule a delayed action.
    function scheduleCalls(VifiGovernance gov, SafeBatch.Call[] memory calls)
        internal
        pure
        returns (SafeBatch.Call[] memory scheduled)
    {
        scheduled = new SafeBatch.Call[](calls.length);
        for (uint256 i = 0; i < calls.length; i++) {
            scheduled[i] = SafeBatch.Call({
                to: address(gov),
                value: 0,
                data: abi.encodeCall(IAccessManager.schedule, (calls[i].to, calls[i].data, 0))
            });
        }
    }

    /// @notice Calls that the same Curator Safe uses after the delay.
    function executeCalls(VifiGovernance gov, SafeBatch.Call[] memory calls)
        internal
        pure
        returns (SafeBatch.Call[] memory executed)
    {
        executed = new SafeBatch.Call[](calls.length);
        for (uint256 i = 0; i < calls.length; i++) {
            executed[i] = SafeBatch.Call({
                to: address(gov),
                value: calls[i].value,
                data: abi.encodeCall(IAccessManager.execute, (calls[i].to, calls[i].data))
            });
        }
    }

    /// @notice Check two existing hooks before a proposal uses their addresses.
    /// @dev The address check is `checkHookAddresses`.
    /// @dev THE UNBOUND CHECKS STAY, because they read MUTABLE state no address proof can touch:
    /// a genuine, correctly-built hook can still already be bound to a pool.
    function checkAdmissionHooks(
        address ssamm,
        address varq,
        uint256 a,
        uint256 tau,
        uint256 ssammSalt,
        uint256 varqSalt,
        MetaVifi _metaVifi
    ) internal {
        checkHookAddresses(ssamm, varq, a, tau, ssammSalt, varqSalt, _metaVifi);
        require(ssAMMHook(ssamm).currencyId() == bytes32(0), "ssamm hook bound");
        require(VARQHook(varq).currencyId() == bytes32(0), "varq hook bound");
        PoolKey memory ssammKey = ssAMMHook(ssamm).poolKey();
        PoolKey memory varqKey = VARQHook(varq).poolKey();
        require(address(ssammKey.hooks) == address(0), "ssamm pool bound");
        require(address(varqKey.hooks) == address(0), "varq pool bound");
    }

    /// @notice `checkHookAddresses` for the currency `toml` describes: the amplification and the commitment
    /// lock the hooks were built with come from the currency's own file.
    function checkCurrencyHooks(
        MetaVifi _metaVifi,
        string memory toml,
        address ssamm,
        address varq,
        uint256 ssammSalt,
        uint256 varqSalt
    ) internal {
        uint256 a = resolveAdmissionCurrency(toml, block.chainid, _metaVifi, ssamm, varq).ssammA;
        checkHookAddresses(ssamm, varq, a, resolveCommitmentLock(toml), ssammSalt, varqSalt, _metaVifi);
    }

    /// @notice Check that two addresses are the first-party hooks, built for this core and currency.
    /// @dev The Curator's proposal and the Issuer's permit signature both run it, so the Issuer signs
    /// the two addresses only after recomputing them, and does not rely on the Curator's check.
    /// @dev THE ADDRESS IS RECOMPUTED, NOT ASKED. A contract can report any amplification,
    /// commitment lock or pool manager it likes through its own getters - those are plain view
    /// calls to code the proposal does not control. A CREATE2 address is
    /// `keccak256(0xff, deployer, salt, keccak256(initcode))`. Both hooks are proxies whose deployer is their
    /// beacon and whose initcode carries the beacon and the hook's parameters but not the logic, so the address
    /// proves those, and `checkSsammBeacon` and `checkVarqBeacon` prove the code the proxies run. Which logic
    /// ran `initialize` the address cannot prove, so the ssAMM proxy's own `a` and `tau` are read too.
    function checkHookAddresses(
        address ssamm,
        address varq,
        uint256 a,
        uint256 tau,
        uint256 ssammSalt,
        uint256 varqSalt,
        MetaVifi _metaVifi
    ) internal {
        HookBeacon beacon = ssammBeaconOf(_metaVifi);
        checkSsammBeacon(beacon, address(_metaVifi));
        require(beacon.isProxy(ssamm), "ssamm hook proxy");
        bytes32 ssammInitcodeHash = hookProxyInitCodeHash(address(beacon), ssammConfig(a, tau));
        require(ssamm == _create2Address(address(beacon), ssammSalt, ssammInitcodeHash), "ssamm hook address");
        require(_holdsParams(ssAMMHook(ssamm), a, tau), "ssamm hook params");
        HookBeacon varqs = varqBeaconOf(_metaVifi);
        checkVarqBeacon(varqs, address(_metaVifi));
        require(varqs.isProxy(varq), "varq hook proxy");
        bytes32 varqInitcodeHash = hookProxyInitCodeHash(address(varqs), "");
        require(varq == _create2Address(address(varqs), varqSalt, varqInitcodeHash), "varq hook address");
    }

    /// @notice The hash of the creation code of `beacon`'s proxy for `config`, built from this checkout's
    /// `BeaconProxy`.
    function hookProxyInitCodeHash(address beacon, bytes memory config) internal pure returns (bytes32) {
        bytes memory initialization = abi.encodeCall(IHookLogic.initialize, (config));
        return keccak256(abi.encodePacked(type(BeaconProxy).creationCode, abi.encode(beacon, initialization)));
    }

    /// @notice Refuses an ssAMM beacon whose code, or whose logic's code, is not this checkout's build for
    /// `core`.
    /// @dev A beacon and a logic built from this checkout are deployed by the caller to compare against. A
    /// script that does not broadcast them sends nothing. The logic goes through `Addresses.CREATE2_PROXY`
    /// because a script may not read its own address, which mining for a direct `new` needs.
    function checkSsammBeacon(HookBeacon beacon, address core) internal {
        address logic = beacon.implementation();
        require(address(beacon).codehash == address(ssammHookBeacon(core, logic)).codehash, "ssamm beacon code");
        (, uint256 salt) = minessAMMLogic(Addresses.CREATE2_PROXY, core, 0);
        require(_isSameLogic(address(ssammLogicViaProxy(core, bytes32(salt))), logic), "ssamm logic code");
    }

    /// @notice `checkSsammBeacon` for the VARQ beacon and its logic.
    function checkVarqBeacon(HookBeacon beacon, address core) internal {
        address logic = beacon.implementation();
        require(address(beacon).codehash == address(varqHookBeacon(core, logic)).codehash, "varq beacon code");
        (, uint256 salt) = mineVARQLogic(Addresses.CREATE2_PROXY, core, 0);
        require(_isSameLogic(address(varqLogicViaProxy(core, bytes32(salt))), logic), "varq logic code");
    }

    /// @dev Whether `logic` has the code of `own`, this checkout's build for the same core. A logic's own address
    /// is the one value in its code that differs between the two.
    function _isSameLogic(address own, address logic) private view returns (bool) {
        return keccak256(_replaceAddress(own.code, own, logic)) == logic.codehash;
    }

    /// @dev `code` with every occurrence of the 20 bytes of `from` replaced by those of `to`, in place.
    function _replaceAddress(bytes memory code, address from, address to) private pure returns (bytes memory) {
        for (uint256 i = 0; i + 20 <= code.length; i++) {
            uint256 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 0x20), i))
            }
            if (address(uint160(word >> 96)) != from) continue;
            assembly ("memory-safe") {
                // The low 12 bytes are written back as they were read.
                mstore(add(add(code, 0x20), i), or(shl(96, to), and(word, 0xffffffffffffffffffffffff)))
            }
        }
        return code;
    }

    /// @notice Validate an LP deposit and return the asset and quoted shares.
    function checkFloatFunding(IERC4626 strategy, address lp, uint256 assets)
        internal
        view
        returns (address asset, uint256 shares)
    {
        require(assets > 0, "float amount");
        require(address(strategy).code.length != 0, "strategy");
        asset = strategy.asset();
        require(asset.code.length != 0, "float asset");
        require(IERC20(asset).balanceOf(lp) >= assets, "float balance");
        require(strategy.maxDeposit(lp) >= assets, "float maxDeposit");
        shares = strategy.previewDeposit(assets);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Upgrades                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One contract that an upgrade moves to new logic.
    struct Upgrade {
        string name;
        DataTypes.UpgradeKind kind; // Unset is the core, which has no kind
        address target; // the proxy, or the beacon of a hook
        address previous; // the logic the target runs now
        address logic;
        bytes data; // the call a proxy runs with its upgrade
    }

    /// @notice The one timelock operation that runs an upgrade, and the call that queues it and the one that runs it.
    struct UpgradeOperation {
        bytes32 id;
        SafeBatch.Call schedule;
        SafeBatch.Call execute;
    }

    /// @dev The three arrays of a timelock batch.
    struct TimelockBatch {
        address[] targets;
        uint256[] values;
        bytes[] payloads;
    }

    /// @dev `MetaVifi`'s constructor arguments. No member is dynamic, so the struct encodes as the argument list.
    struct CoreArgs {
        address usdc;
        address poolManager;
        uint256 rrMax;
        address governance;
        uint256 pauseMax;
        uint256 defendWindow;
        uint256 defendCapBps;
        MetaVifi.TerminationParams termination;
        address upgrader;
    }

    function upgradeKind(string memory name) internal pure returns (DataTypes.UpgradeKind) {
        bytes32 id = keccak256(bytes(name));
        if (id == keccak256("MetaVifi")) return DataTypes.UpgradeKind.Unset;
        if (id == keccak256("ssAMMHook")) return DataTypes.UpgradeKind.ssAMMHook;
        if (id == keccak256("VARQHook")) return DataTypes.UpgradeKind.VARQHook;
        if (id == keccak256("vpAMMHook")) return DataTypes.UpgradeKind.vpAMMHook;
        if (id == keccak256("OracleGate")) return DataTypes.UpgradeKind.OracleGate;
        if (id == keccak256("OracleZk")) return DataTypes.UpgradeKind.OracleZk;
        require(id == keccak256("VifiUSDC"), "upgrade name");
        return DataTypes.UpgradeKind.Vault;
    }

    function _isHook(DataTypes.UpgradeKind kind) private pure returns (bool) {
        return kind == DataTypes.UpgradeKind.ssAMMHook || kind == DataTypes.UpgradeKind.VARQHook
            || kind == DataTypes.UpgradeKind.vpAMMHook;
    }

    /// @notice The proxy that holds `kind`'s logic address, or the beacon of a hook, read from the live core.
    function upgradeTarget(DataTypes.UpgradeKind kind, address core) internal view returns (address) {
        if (kind == DataTypes.UpgradeKind.Unset) return core;
        // The core has no getter for its vault, which is slot 3 of its layout.
        if (kind == DataTypes.UpgradeKind.Vault) {
            return address(uint160(uint256(MetaVifi(core).extsload(bytes32(uint256(3))))));
        }
        ViFiFactory f = ViFiFactory(MetaVifi(core).factory());
        if (kind == DataTypes.UpgradeKind.ssAMMHook) return f.ssammBeacon();
        if (kind == DataTypes.UpgradeKind.VARQHook) return f.varqBeacon();
        if (kind == DataTypes.UpgradeKind.vpAMMHook) {
            return address(uint160(uint256(StdConstants.VM.load(f.vpammHook(), ERC1967Utils.BEACON_SLOT))));
        }
        if (kind == DataTypes.UpgradeKind.OracleGate) return f.oracleGate();
        return OracleGate(f.oracleGate()).zk();
    }

    function liveLogic(DataTypes.UpgradeKind kind, address target) internal view returns (address) {
        if (_isHook(kind)) return HookBeacon(target).implementation();
        return address(uint160(uint256(StdConstants.VM.load(target, ERC1967Utils.IMPLEMENTATION_SLOT))));
    }

    /// @notice The creation code of `kind`'s logic from this checkout, with the constructor arguments that the live
    /// core and `config.toml` give.
    function upgradeInitcode(DataTypes.UpgradeKind kind, address core, string memory toml)
        internal
        view
        returns (bytes memory)
    {
        if (kind == DataTypes.UpgradeKind.Unset) {
            return abi.encodePacked(type(MetaVifi).creationCode, abi.encode(_coreArgs(core, toml)));
        }
        if (kind == DataTypes.UpgradeKind.Vault) {
            MetaVifi meta = MetaVifi(core);
            return
                abi.encodePacked(type(VifiUSDC).creationCode, abi.encode(core, address(meta.usdc()), meta.governance()));
        }
        bytes memory code;
        if (kind == DataTypes.UpgradeKind.ssAMMHook) code = type(ssAMMHook).creationCode;
        else if (kind == DataTypes.UpgradeKind.VARQHook) code = type(VARQHook).creationCode;
        else if (kind == DataTypes.UpgradeKind.vpAMMHook) code = type(vpAMMHook).creationCode;
        else if (kind == DataTypes.UpgradeKind.OracleGate) code = type(OracleGate).creationCode;
        else code = type(OracleZk).creationCode;
        return abi.encodePacked(code, abi.encode(core));
    }

    function _coreArgs(address core, string memory toml) private view returns (CoreArgs memory a) {
        MetaVifi meta = MetaVifi(core);
        a.usdc = address(meta.usdc());
        a.poolManager = address(meta.poolManager());
        a.governance = meta.governance();
        a.upgrader = meta.upgrader();
        a.rrMax = resolveRrMax(toml);
        a.pauseMax = resolvePauseMax(toml);
        a.defendWindow = resolveDefendWindow(toml);
        a.defendCapBps = resolveDefendCapBps(toml);
        a.termination = _terminationParams(resolveTermination(toml));
    }

    /// @notice Deploys new logic for `kind` through `Addresses.CREATE2_PROXY`, or returns what already sits there.
    /// @dev A hook's salt is mined from `startSalt` for its permission bits, past addresses that hold code. Every
    /// other logic takes `startSalt` itself.
    function deployUpgradeLogic(DataTypes.UpgradeKind kind, address core, string memory toml, uint256 startSalt)
        internal
        returns (address)
    {
        uint256 salt = startSalt;
        if (kind == DataTypes.UpgradeKind.ssAMMHook) {
            (, salt) = minessAMMLogic(Addresses.CREATE2_PROXY, core, startSalt);
        } else if (kind == DataTypes.UpgradeKind.VARQHook) {
            (, salt) = mineVARQLogic(Addresses.CREATE2_PROXY, core, startSalt);
        } else if (kind == DataTypes.UpgradeKind.vpAMMHook) {
            (, salt) = minevpAMMLogic(Addresses.CREATE2_PROXY, core, startSalt);
        }
        return _deployOrReuse(upgradeInitcode(kind, core, toml), bytes32(salt));
    }

    /// @notice Refuses logic that is not the CREATE2 deployment of `upgradeInitcode` through
    /// `Addresses.CREATE2_PROXY` at a salt from `startSalt` on.
    /// @dev The address proves the code and every constructor argument, those with no getter included.
    function checkUpgradeLogic(
        DataTypes.UpgradeKind kind,
        address logic,
        address core,
        string memory toml,
        uint256 startSalt
    ) internal view {
        bytes32 initcodeHash = keccak256(upgradeInitcode(kind, core, toml));
        for (uint256 i = 0; i < HOOK_MINE_LIMIT; i++) {
            if (_create2Address(Addresses.CREATE2_PROXY, startSalt + i, initcodeHash) == logic) return;
        }
        revert("logic is not this build's CREATE2 deployment");
    }

    /// @notice Reads `Name:0xLogic`, or `Name:0xLogic:0xData` for a proxy, comma separated, in the order the calls
    /// run.
    function parseUpgrades(address core, string memory upgrade) internal view returns (Upgrade[] memory upgrades) {
        string[] memory items = StdConstants.VM.split(upgrade, ",");
        upgrades = new Upgrade[](items.length);
        for (uint256 i = 0; i < items.length; i++) {
            upgrades[i] = _parseUpgrade(core, items[i]);
        }
    }

    function _parseUpgrade(address core, string memory item) private view returns (Upgrade memory u) {
        string[] memory parts = StdConstants.VM.split(item, ":");
        require(parts.length == 2 || parts.length == 3, "upgrade entry");
        u.name = parts[0];
        u.kind = upgradeKind(parts[0]);
        u.target = upgradeTarget(u.kind, core);
        u.previous = liveLogic(u.kind, u.target);
        u.logic = StdConstants.VM.parseAddress(parts[1]);
        require(u.logic.code.length != 0, "logic has no code");
        require(u.logic != u.previous, "logic already runs");
        if (parts.length == 3) {
            require(!_isHook(u.kind), "a hook takes no data");
            u.data = StdConstants.VM.parseBytes(parts[2]);
        }
    }

    /// @notice `upgradeTo` for a hook beacon, `upgradeToAndCall` for a proxy.
    function upgradeCalls(Upgrade[] memory upgrades) internal pure returns (SafeBatch.Call[] memory calls) {
        calls = new SafeBatch.Call[](upgrades.length);
        for (uint256 i = 0; i < upgrades.length; i++) {
            Upgrade memory u = upgrades[i];
            bytes memory data = _isHook(u.kind)
                ? abi.encodeCall(IHookBeacon.upgradeTo, (u.logic))
                : abi.encodeCall(UUPSUpgradeable.upgradeToAndCall, (u.logic, u.data));
            calls[i] = SafeBatch.Call({to: u.target, value: 0, data: data});
        }
    }

    /// @dev One `scheduleBatch` and `executeBatch`, also for one call. The salt is the first number from 0 whose
    /// operation has not run, so the same calls keep one id until they run. `make check-upgrade` computes the same
    /// id.
    function upgradeOperation(TimelockController timelock, SafeBatch.Call[] memory calls)
        internal
        view
        returns (UpgradeOperation memory op)
    {
        TimelockBatch memory batch = _timelockBatch(calls);
        uint256 salt = 0;
        op.id = _batchId(timelock, batch, salt);
        while (timelock.isOperationDone(op.id)) {
            salt++;
            op.id = _batchId(timelock, batch, salt);
        }
        op.schedule = SafeBatch.Call({to: address(timelock), value: 0, data: _scheduleData(timelock, batch, salt)});
        op.execute = SafeBatch.Call({to: address(timelock), value: 0, data: _executeData(batch, salt)});
    }

    function _timelockBatch(SafeBatch.Call[] memory calls) private pure returns (TimelockBatch memory batch) {
        batch.targets = new address[](calls.length);
        batch.values = new uint256[](calls.length);
        batch.payloads = new bytes[](calls.length);
        for (uint256 i = 0; i < calls.length; i++) {
            batch.targets[i] = calls[i].to;
            batch.payloads[i] = calls[i].data;
        }
    }

    function _batchId(TimelockController timelock, TimelockBatch memory b, uint256 salt)
        private
        pure
        returns (bytes32)
    {
        return timelock.hashOperationBatch(b.targets, b.values, b.payloads, bytes32(0), bytes32(salt));
    }

    function _scheduleData(TimelockController timelock, TimelockBatch memory b, uint256 salt)
        private
        view
        returns (bytes memory)
    {
        return abi.encodeCall(
            TimelockController.scheduleBatch,
            (b.targets, b.values, b.payloads, bytes32(0), bytes32(salt), timelock.getMinDelay())
        );
    }

    function _executeData(TimelockBatch memory b, uint256 salt) private pure returns (bytes memory) {
        return
            abi.encodeCall(
                TimelockController.executeBatch, (b.targets, b.values, b.payloads, bytes32(0), bytes32(salt))
            );
    }
}
