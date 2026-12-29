// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {
    AYC_READ_GAS_MAX,
    AYC_READ_GAS_MIN,
    AYC_WRITE_GAS_MAX,
    AYC_WRITE_GAS_MIN
} from "src/interfaces/IBaseAYCAdapter.sol";
import {Test} from "@forge-std/Test.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {AYC_GAIN_RATE_MAX_BPS, AYC_GAIN_RATE_MIN_BPS} from "src/lib/AycLib.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the network config, the
/// resolver and the currency file's chain tables are reached through this thin wrapper.
contract NetworkConfigWrapper {
    function upgradeDelay(string memory toml, uint256 chainId) external pure returns (uint256) {
        return Deploy.resolveUpgradeDelay(toml, chainId);
    }

    function admissionParams(string memory toml, uint256 chainId, address venue)
        external
        view
        returns (DataTypes.AdmissionParams memory)
    {
        return Deploy.resolveAdmissionParams(toml, chainId, venue);
    }

    function readGas(string memory toml, uint256 chainId, address venue) external view returns (uint256) {
        return Deploy.resolveReadGas(toml, chainId, venue);
    }

    function writeGas(string memory toml, uint256 chainId, address venue) external view returns (uint256) {
        return Deploy.resolveWriteGas(toml, chainId, venue);
    }

    function networkConfig(uint256 chainId) external pure returns (Deploy.NetworkConfig memory) {
        return Deploy.networkConfig(chainId);
    }

    function resolve(address mapped, address supplied, string memory name) external view returns (address) {
        return Deploy.resolve(mapped, supplied, name);
    }

    function resolveCurrency(string memory toml, uint256 chainId)
        external
        view
        returns (ViFiFactory.CurrencyParams memory)
    {
        return Deploy.resolveCurrency(toml, chainId, address(1), address(2), address(3));
    }

    function resolveCommitmentLock(string memory toml) external pure returns (uint256) {
        return Deploy.resolveCommitmentLock(toml);
    }

    function resolveGovernance(string memory toml, uint256 chainId)
        external
        view
        returns (VifiGovernance.Appointment memory)
    {
        return Deploy.resolveGovernance(toml, chainId);
    }

    function checkGovernanceCode(VifiGovernance.Appointment memory a) external view {
        Deploy.checkGovernanceCode(a);
    }

    function seedAmountAtGenesis(string memory toml, uint256 chainId) external view returns (uint256) {
        return Deploy.seedAmountAtGenesis(toml, chainId);
    }
}

/// @notice The per-network config, the one rule every chain-varying protocol address resolves
/// by, and the chain tables of the committed currency file. No fork, no RPC.
/// @dev WHAT THIS PINS AND WHAT IT CANNOT. It pins which constant each network selects, every
/// branch of `resolve`, and which `rwa` and `premium` the currency file carries per chain.
/// It cannot pin that those addresses hold code on
/// the live chain; that is `test/Addresses.t.sol` and `test/Sepolia.t.sol` on forks, and the
/// scripts' own code checks before a broadcast.
contract NetworkConfigTest is Test {
    string internal constant CURRENCY_CONFIG_PATH = "config/ngn.config.toml";

    /// @dev A chain id with no `[governance.<chainId>]` table in the committed config: Ethereum mainnet.
    uint256 internal constant UNLISTED_CHAIN = 1;

    NetworkConfigWrapper internal wrapper;
    string internal currencyToml;
    string internal config;

    /// @dev Two addresses that hold code, standing in for a rented and a supplied dependency.
    address internal mapped;
    address internal supplied;

    function setUp() public {
        wrapper = new NetworkConfigWrapper();
        currencyToml = vm.readFile(CURRENCY_CONFIG_PATH);
        config = vm.readFile("config.toml");
        mapped = address(wrapper);
        supplied = address(this);
    }

    function test_networkConfig_baseMapsEveryDependency() public view {
        Deploy.NetworkConfig memory network = wrapper.networkConfig(Addresses.BASE);
        assertEq(network.usdc, Addresses.USDC, "usdc");
        assertEq(network.poolManager, Addresses.POOL_MANAGER, "poolmanager");
        assertEq(network.aycVenue, Addresses.MORPHO_PRIME_USDC, "ayc venue");
    }

    /// @dev USDC is unmapped although Circle deploys it on Base Sepolia: the testnet float runs
    /// over the mock, so a run without `USDC=` must be refused rather than rebound to Circle's.
    function test_networkConfig_baseSepoliaMapsOnlyTheRentedV4Infra() public view {
        Deploy.NetworkConfig memory network = wrapper.networkConfig(Addresses.BASE_SEPOLIA);
        assertEq(network.poolManager, Addresses.POOL_MANAGER_BASE_SEPOLIA, "poolmanager");
        assertEq(network.usdc, address(0), "usdc is the operator's");
        assertEq(network.aycVenue, address(0), "ayc venue is the operator's");
    }

    function test_networkConfig_unlistedChainIsEmpty() public view {
        Deploy.NetworkConfig memory network = wrapper.networkConfig(31_337);
        assertEq(network.usdc, address(0), "usdc");
        assertEq(network.poolManager, address(0), "poolmanager");
        assertEq(network.aycVenue, address(0), "ayc venue");
    }

    function test_resolve_mappedTakesTheNetworkAddress() public view {
        assertEq(wrapper.resolve(mapped, address(0), "usdc"), mapped);
    }

    function test_resolve_mappedRefusesAnArgument() public {
        vm.expectRevert(bytes("usdc: mapped on this chain, drop the argument"));
        wrapper.resolve(mapped, supplied, "usdc");
    }

    function test_resolve_unmappedTakesTheArgument() public view {
        assertEq(wrapper.resolve(address(0), supplied, "usdc"), supplied);
    }

    function test_resolve_unmappedRefusesAMissingArgument() public {
        vm.expectRevert(bytes("usdc: unmapped on this chain, pass it"));
        wrapper.resolve(address(0), address(0), "usdc");
    }

    function test_resolve_refusesAMappedAddressWithoutCode() public {
        vm.expectRevert(bytes("usdc"));
        wrapper.resolve(makeAddr("codeless"), address(0), "usdc");
    }

    function test_resolve_refusesASuppliedAddressWithoutCode() public {
        vm.expectRevert(bytes("usdc"));
        wrapper.resolve(address(0), makeAddr("codeless"), "usdc");
    }

    /// @dev The mainnet table must name the same cNGN `script/helpers/Addresses.sol` carries the
    /// evidence for, so the TOML cannot drift from the constants the fork tests pin.
    function test_resolveCurrency_baseTableIsTheEvidencedConstants() public view {
        ViFiFactory.CurrencyParams memory p = wrapper.resolveCurrency(currencyToml, Addresses.BASE);
        assertEq(p.rwaFiat, Addresses.CNGN, "rwa is cNGN");
    }

    function test_resolveCurrency_baseSepoliaTableIsTheMocks() public view {
        ViFiFactory.CurrencyParams memory p = wrapper.resolveCurrency(currencyToml, Addresses.BASE_SEPOLIA);
        assertEq(p.rwaFiat, 0x40177725C6a68f33F483D1D702aC4aA6A9c0BFa2, "rwa is the MockFiat");
    }

    /// @dev Each chain has its own premium and its own Issuer in `[currency.<chainId>]`.
    function test_resolveCurrency_rateKeysArePerChain() public view {
        ViFiFactory.CurrencyParams memory base = wrapper.resolveCurrency(currencyToml, Addresses.BASE);
        ViFiFactory.CurrencyParams memory sepolia = wrapper.resolveCurrency(currencyToml, Addresses.BASE_SEPOLIA);
        assertEq(base.currencyName, "NGN", "the name both legs and the id are derived from");
        assertEq(base.issuer, vm.parseTomlAddress(currencyToml, ".currency.8453.issuer"), "the mainnet Issuer");
        assertEq(sepolia.issuer, vm.parseTomlAddress(currencyToml, ".currency.84532.issuer"), "the Sepolia Issuer");
        assertEq(base.provision, sepolia.provision, "provision");
        assertEq(base.buffer, sepolia.buffer, "buffer");
        assertEq(base.ssammA, sepolia.ssammA, "A");
        assertEq(base.vpammTickSpacing, sepolia.vpammTickSpacing, "tick spacing");
        assertEq(base.premium, 66_450_000_000_000_000_000, "the mainnet premium is its own stated value");
        assertEq(sepolia.premium, 66_450_000_000_000_000_000, "the Sepolia premium");
        uint256 genesisRate = vm.parseUint(vm.parseTomlString(currencyToml, ".zk_oracle.genesis_rate"));
        assertEq(base.premium, genesisRate / 20, "the premium is 5% of the configured genesis rate");
    }

    function test_resolveCurrency_refusesAChainWithNoTable() public {
        vm.expectRevert(bytes("currency: no table for this chain"));
        wrapper.resolveCurrency(currencyToml, 31_337);
    }

    /// @dev A plain `uint24(...)` cast wraps instead of reverting, so a fee of
    /// `2**24` silently became `0` (an accepted configuration) rather than a refusal.
    function test_resolveCurrency_refusesAnOversizedVpammFee() public {
        vm.expectRevert(abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 24, 16_777_216));
        wrapper.resolveCurrency(_minimalCurrencyToml("16777216", "60"), Addresses.BASE_SEPOLIA);
    }

    /// @dev Same gap, the `int24` tick spacing side: `2**23` wraps instead of refusing.
    function test_resolveCurrency_refusesAnOversizedTickSpacing() public {
        vm.expectRevert(abi.encodeWithSelector(SafeCast.SafeCastOverflowedIntDowncast.selector, 24, 8_388_608));
        wrapper.resolveCurrency(_minimalCurrencyToml("0", "8388608"), Addresses.BASE_SEPOLIA);
    }

    /// @dev The in-range values still resolve, proving the two tests above fail on the cast
    /// and not on some other part of this minimal file.
    function test_resolveCurrency_minimalTomlResolvesInRange() public view {
        ViFiFactory.CurrencyParams memory p =
            wrapper.resolveCurrency(_minimalCurrencyToml("0", "60"), Addresses.BASE_SEPOLIA);
        assertEq(p.vpammFee, 0, "fee");
        assertEq(p.vpammTickSpacing, 60, "tick spacing");
    }

    /// @dev Every key `Deploy.resolveCurrency` reads, at the minimum shape it accepts, so the
    /// vpAMM cast tests above fail for the cast and nothing else.
    function _minimalCurrencyToml(string memory vpammFee, string memory tickSpacing)
        internal
        pure
        returns (string memory)
    {
        return _currencyToml("", vpammFee, tickSpacing, _chainTable(Addresses.BASE_SEPOLIA, address(1)));
    }

    /// @dev The minimal currency file with `topLevel` lines under `[currency]` and `chainTables` last.
    function _currencyToml(
        string memory topLevel,
        string memory vpammFee,
        string memory tickSpacing,
        string memory chainTables
    ) internal pure returns (string memory) {
        return string.concat(
            "[currency]\n",
            "currency_name = \"TST\"\n",
            topLevel,
            "theta_min = \"100000000000000000\"\n",
            "[currency.genesis]\n",
            "provision = \"100000000000\"\n",
            "buffer = \"0\"\n",
            "[currency.fee]\n",
            "gamma = \"1000000000000000\"\n",
            "alpha_bps = 0\n",
            "[currency.ssamm]\n",
            "amplification = 1000\n",
            "fee = 0\n",
            "[currency.vpamm]\n",
            "fee = ",
            vpammFee,
            "\n",
            "tick_spacing = ",
            tickSpacing,
            "\n",
            chainTables
        );
    }

    /// @dev A `[currency.<chainId>]` table that names `issuer_`.
    function _chainTable(uint256 chainId, address issuer_) internal pure returns (string memory) {
        return string.concat(_chainTableWithoutIssuer(chainId), "issuer = \"", vm.toString(issuer_), "\"\n");
    }

    function _chainTableWithoutIssuer(uint256 chainId) internal pure returns (string memory) {
        return string.concat(
            "[currency.",
            vm.toString(chainId),
            "]\n",
            "rwa = \"0x0000000000000000000000000000000000000002\"\n",
            "premium = \"0\"\n"
        );
    }

    /// @dev `tau`, an `ssAMMHook` constructor argument the mine needs before the hook exists
    /// (D117), separate from `resolveCurrency` for that reason.
    function test_resolveCommitmentLock_readsTheConfiguredTau() public view {
        assertEq(wrapper.resolveCommitmentLock(currencyToml), 7 days, "tau from config/ngn.config.toml");
    }

    /// @dev Guarded here rather than left to `ViFiFactory`: an under-floor `tau` would still mine
    /// and deploy a real `ssAMMHook` before `createCurrency` ever reads it back off the hook and
    /// refuses `Factory__CommitmentLockTooShort` -- a wasted broadcast this catches one frame earlier.
    function test_resolveCommitmentLock_refusesUnderOneDay() public {
        string memory badToml = "[currency.ssamm]\ncommitment_lock = 3600\n";
        vm.expectRevert(bytes("commitment_lock"));
        wrapper.resolveCommitmentLock(badToml);
    }

    /// @dev The ceiling is guarded at the same frame, for the same reason as the floor: a lock above
    /// 90 days would mine and deploy a hook the factory then refuses.
    function test_resolveCommitmentLock_refusesAboveNinetyDays() public {
        vm.expectRevert(bytes("commitment_lock"));
        wrapper.resolveCommitmentLock("[currency.ssamm]\ncommitment_lock = 7_776_001\n");
        vm.expectRevert(bytes("commitment_lock"));
        wrapper.resolveCommitmentLock(
            "[currency.ssamm]\ncommitment_lock = \"115792089237316195423570985008687907853269984665640564039457584007913129639935\"\n"
        );
    }

    function test_resolveCommitmentLock_admitsBothEdges() public view {
        assertEq(wrapper.resolveCommitmentLock("[currency.ssamm]\ncommitment_lock = 86_400\n"), 1 days, "the floor");
        assertEq(
            wrapper.resolveCommitmentLock("[currency.ssamm]\ncommitment_lock = 7_776_000\n"), 90 days, "the ceiling"
        );
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The three shipped currencies                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The Issuer's approval the runbook quotes for NGN, W_F = 0.1 * provision * (O_R + I_R),
    /// scaled to the live 6-dp cNGN mock's decimals. Forked because the scale is read off the token.
    /// COP and TTD are pinned in `CurrencyAdmission.t.sol` against fresh mocks at their 18 dp.
    function test_seedAmountAtGenesis_isTheRunbookFigureForNgn() public {
        vm.createSelectFork(vm.envString("RPC_BASE_SEPOLIA"));
        // The `setUp` wrapper lives on the pre-fork chain; this one lives on the fork.
        NetworkConfigWrapper forked = new NetworkConfigWrapper();
        assertEq(forked.seedAmountAtGenesis(currencyToml, Addresses.BASE_SEPOLIA), 13_954_500e6, "NGN");
    }

    function test_resolveCurrency_threeCurrenciesCarryTheirProvisions() public view {
        assertEq(_sepolia("config/ngn.config.toml").provision, 100_000e6, "NGN");
        assertEq(_sepolia("config/cop.config.toml").provision, 185_000e6, "COP");
        assertEq(_sepolia("config/ttd.config.toml").provision, 250_000e6, "TTD");
        assertEq(_sepolia("config/ars.config.toml").provision, 100_000e6, "ARS");
    }

    /// @dev I_R is the parallel premium over the official rate: 8.3 - 6.8 TTD per USD.
    function test_resolveCurrency_ttdPremiumIsParallelMinusOfficial() public view {
        ViFiFactory.CurrencyParams memory p = _sepolia("config/ttd.config.toml");
        assertEq(p.currencyName, "TTD", "name");
        assertEq(p.premium, 8.3e18 - 6.8e18, "I_R = parallel - O_R");
    }

    /// @dev I_R is the parallel premium over the official rate: 1,600 - 1,540 ARS per USD.
    function test_resolveCurrency_arsPremiumIsParallelMinusOfficial() public view {
        ViFiFactory.CurrencyParams memory p = _sepolia("config/ars.config.toml");
        assertEq(p.currencyName, "ARS", "name");
        assertEq(p.premium, 1_600e18 - 1_540e18, "I_R = parallel - O_R");
    }

    /// @dev cNGN matches the real Base token's 6 dp; the currencies with no real token yet are 18.
    function test_resolveRwaFiatMeta_decimalsPerCurrency() public view {
        (,, uint8 ngn) = Deploy.resolveRwaFiatMeta(vm.readFile("config/ngn.config.toml"));
        (string memory copName,, uint8 cop) = Deploy.resolveRwaFiatMeta(vm.readFile("config/cop.config.toml"));
        (string memory ttdName,, uint8 ttd) = Deploy.resolveRwaFiatMeta(vm.readFile("config/ttd.config.toml"));
        (string memory arsName,, uint8 ars) = Deploy.resolveRwaFiatMeta(vm.readFile("config/ars.config.toml"));
        assertEq(ngn, 6, "cNGN");
        assertEq(cop, 6, "cCOP, the existing 6-dp Sepolia token");
        assertEq(ttd, 18, "cTTD");
        assertEq(copName, "cCOP", "cCOP name");
        assertEq(ttdName, "cTTD", "cTTD name");
        assertEq(ars, 18, "cARS");
        assertEq(arsName, "cARS", "cARS name");
    }

    function _sepolia(string memory path) internal view returns (ViFiFactory.CurrencyParams memory) {
        return wrapper.resolveCurrency(vm.readFile(path), Addresses.BASE_SEPOLIA);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The Issuer, per chain                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Two chain tables with two different Issuers: each chain reads its own.
    function test_resolveCurrency_issuerIsReadFromTheChainTable() public view {
        address mainnetIssuer = address(0xA11CE);
        address sepoliaIssuer = address(0xB0B);
        string memory toml = _currencyToml(
            "",
            "0",
            "60",
            string.concat(
                _chainTable(Addresses.BASE, mainnetIssuer), _chainTable(Addresses.BASE_SEPOLIA, sepoliaIssuer)
            )
        );
        assertEq(wrapper.resolveCurrency(toml, Addresses.BASE).issuer, mainnetIssuer, "Base mainnet");
        assertEq(wrapper.resolveCurrency(toml, Addresses.BASE_SEPOLIA).issuer, sepoliaIssuer, "Base Sepolia");
    }

    /// @dev A plain account is accepted on Base mainnet: nothing requires the Issuer to be a contract.
    function test_resolveCurrency_anAccountIssuerIsAcceptedOnBaseMainnet() public view {
        address account = address(0xE0A);
        assertEq(account.code.length, 0, "an account has no code");
        string memory toml = _currencyToml("", "0", "60", _chainTable(Addresses.BASE, account));
        assertEq(wrapper.resolveCurrency(toml, Addresses.BASE).issuer, account, "the account is the Issuer");
    }

    /// @dev A contract Issuer, a Safe in practice, is accepted as well.
    function test_resolveCurrency_aContractIssuerIsAccepted() public view {
        string memory toml = _currencyToml("", "0", "60", _chainTable(Addresses.BASE, address(wrapper)));
        assertEq(wrapper.resolveCurrency(toml, Addresses.BASE).issuer, address(wrapper), "the contract is the Issuer");
    }

    /// @dev The chain's table has no `issuer`: refused by name, whether or not another chain's table has one.
    function test_resolveCurrency_refusesAChainTableWithNoIssuer() public {
        string memory toml = _currencyToml(
            "",
            "0",
            "60",
            string.concat(
                _chainTable(Addresses.BASE, address(0xA11CE)), _chainTableWithoutIssuer(Addresses.BASE_SEPOLIA)
            )
        );
        vm.expectRevert(bytes("issuer: not set for this chain"));
        wrapper.resolveCurrency(toml, Addresses.BASE_SEPOLIA);
        assertEq(wrapper.resolveCurrency(toml, Addresses.BASE).issuer, address(0xA11CE), "the other chain still reads");
    }

    /// @dev The old layout, one `issuer` under `[currency]`, no longer names an Issuer for any chain.
    function test_resolveCurrency_aTopLevelIssuerIsNotRead() public {
        string memory toml = _currencyToml(
            string.concat("issuer = \"", vm.toString(address(0xA11CE)), "\"\n"),
            "0",
            "60",
            _chainTableWithoutIssuer(Addresses.BASE_SEPOLIA)
        );
        vm.expectRevert(bytes("issuer: not set for this chain"));
        wrapper.resolveCurrency(toml, Addresses.BASE_SEPOLIA);
    }

    function test_resolveCurrency_refusesAZeroIssuer() public {
        string memory toml = _currencyToml("", "0", "60", _chainTable(Addresses.BASE_SEPOLIA, address(0)));
        vm.expectRevert(bytes("issuer"));
        wrapper.resolveCurrency(toml, Addresses.BASE_SEPOLIA);
    }

    /// @dev Every shipped currency file names its Issuer in each chain table and keeps none under `[currency]`.
    function test_shippedCurrencyFiles_nameTheIssuerPerChain() public view {
        string[4] memory paths =
            ["config/ngn.config.toml", "config/cop.config.toml", "config/ttd.config.toml", "config/ars.config.toml"];
        for (uint256 i = 0; i < paths.length; i++) {
            string memory toml = vm.readFile(paths[i]);
            assertFalse(vm.keyExistsToml(toml, ".currency.issuer"), string.concat(paths[i], ": no top-level issuer"));
            assertTrue(vm.keyExistsToml(toml, ".currency.84532.issuer"), string.concat(paths[i], ": Base Sepolia"));
            assertTrue(wrapper.resolveCurrency(toml, Addresses.BASE_SEPOLIA).issuer != address(0), paths[i]);
        }
        assertTrue(vm.keyExistsToml(currencyToml, ".currency.8453.issuer"), "NGN names its Base mainnet Issuer");
        assertTrue(wrapper.resolveCurrency(currencyToml, Addresses.BASE).issuer != address(0), "NGN, Base mainnet");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Governance appointment                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_resolveGovernance_baseSepoliaTableIsTheFiveSafes() public view {
        VifiGovernance.Appointment memory a = wrapper.resolveGovernance(config, Addresses.BASE_SEPOLIA);
        assertEq(a.admin, 0x3f515e78C08c2b64aDd3648958e57B575D846FD4, "admin safe");
        assertEq(a.owner, 0x807c412fe3dD66a21C27424C1AcF33709f9a9397, "owner safe");
        assertEq(a.curator, 0xE46519184Cd56Eb280C129b0FEda4A98bf3429F3, "curator safe");
        assertEq(a.allocator, 0xC31bcB72f87C25954A4a855d5c8e62A15535C27c, "allocator safe");
        assertEq(a.guardian, 0xf58aC8A8D935dC027C4ea146039B1F6Ac154597F, "guardian safe");
    }

    /// @dev The Safes exist on one chain only, so a chain without a table is refused by name rather
    /// than parsed into five zero appointments.
    function test_resolveGovernance_refusesAChainWithNoTable() public {
        vm.expectRevert(bytes("governance: no table for this chain"));
        wrapper.resolveGovernance(config, UNLISTED_CHAIN);
    }

    /// @dev Base mainnet has a table whose five holders are the zero placeholder, because its Safes do not
    /// exist yet. The shipped file must not deploy: a mainnet run stops here until all five are filled in.
    function test_resolveGovernance_baseMainnetPlaceholdersAreRefused() public {
        vm.expectRevert(bytes("governance: zero holder"));
        wrapper.resolveGovernance(config, Addresses.BASE);
    }

    /// @dev One zero among five filled holders is refused, for each of the five in turn, so a half-filled
    /// table cannot deploy and no single holder's check can be dropped unseen.
    function test_resolveGovernance_refusesEachZeroHolderAlone() public {
        string[5] memory roles = ["admin", "owner", "curator", "allocator", "guardian"];
        for (uint256 i = 0; i < roles.length; i++) {
            string memory toml = "[governance.8453]\n";
            for (uint256 j = 0; j < roles.length; j++) {
                address holder = i == j ? address(0) : address(uint160(0xA1 + j));
                toml = string.concat(toml, roles[j], " = \"", vm.toString(holder), "\"\n");
            }
            vm.expectRevert(bytes("governance: zero holder"));
            wrapper.resolveGovernance(toml, Addresses.BASE);
        }
    }

    /// @dev A table that exists but leaves a holder out is refused by the holder's name, for each of the five.
    function test_resolveGovernance_refusesEachMissingHolder() public {
        string[5] memory roles = ["admin", "owner", "curator", "allocator", "guardian"];
        for (uint256 i = 0; i < roles.length; i++) {
            string memory toml = _governanceToml(Addresses.BASE, roles[i]);
            vm.expectRevert(bytes(string.concat("governance: no ", roles[i], " for this chain")));
            wrapper.resolveGovernance(toml, Addresses.BASE);
        }
    }

    /// @dev All five present and non-zero: the table reads back as written.
    function test_resolveGovernance_aFilledTableIsRead() public view {
        VifiGovernance.Appointment memory a =
            wrapper.resolveGovernance(_governanceToml(Addresses.BASE, ""), Addresses.BASE);
        assertEq(a.admin, address(0xA1), "admin");
        assertEq(a.owner, address(0xA2), "owner");
        assertEq(a.curator, address(0xA3), "curator");
        assertEq(a.allocator, address(0xA4), "allocator");
        assertEq(a.guardian, address(0xA5), "guardian");
    }

    /// @dev `[governance.<chainId>]` with the five holders as `0xA1` to `0xA5`, leaving out the role named in
    /// `omit` (an empty string leaves none out).
    function _governanceToml(uint256 chainId, string memory omit) internal pure returns (string memory toml) {
        string[5] memory roles = ["admin", "owner", "curator", "allocator", "guardian"];
        toml = string.concat("[governance.", vm.toString(chainId), "]\n");
        for (uint256 i = 0; i < roles.length; i++) {
            if (keccak256(bytes(roles[i])) == keccak256(bytes(omit))) continue;
            toml = string.concat(toml, roles[i], " = \"", vm.toString(address(uint160(0xA1 + i))), "\"\n");
        }
    }

    /// @dev Owner ruling 2026-12-07: a delay is read from the role on chain and never from this file, so
    /// no chain keeps a delays table. A second copy would drift from the role.
    function test_config_holdsNoDelayForAnyChain() public view {
        assertFalse(vm.keyExistsToml(config, ".governance.84532.delays"), "no Base Sepolia delays table");
        assertFalse(vm.keyExistsToml(config, ".governance.8453.delays"), "no Base mainnet delays table");
        assertTrue(vm.keyExistsToml(config, ".governance.84532"), "the Base Sepolia holders stay");
        assertTrue(vm.keyExistsToml(config, ".governance.8453"), "the Base mainnet holders table stays");
    }

    /// @dev The deploy key, not the appointment, is what `VifiGovernance` is constructed with, so
    /// its zero-appointment refusal never sees these; a zero holder would be granted a role by the
    /// sweep. Refused by name here instead.
    function test_resolveGovernance_refusesAZeroHolder() public {
        string memory toml = string.concat(
            "[governance.84532]\n",
            "admin = \"0x48CEA3b57f0A00dE5304606cfD0067B9a9AFF4d4\"\n",
            "owner = \"0x8d718BE4b8B865be5A06E3e77460BBF8ec4a9129\"\n",
            "curator = \"0x0000000000000000000000000000000000000000\"\n",
            "allocator = \"0x22e42fBB99C07375360c015978c3d0817e59F3D3\"\n",
            "guardian = \"0xBC199c36Ec9780EcB8b68984EE02A6be6Fd3c8Fa\"\n"
        );
        vm.expectRevert(bytes("governance: zero holder"));
        wrapper.resolveGovernance(toml, Addresses.BASE_SEPOLIA);
    }

    function test_checkGovernanceCode_refusesACodelessAdmin() public {
        VifiGovernance.Appointment memory a = _codedAppointment();
        a.admin = makeAddr("eoa admin");
        vm.expectRevert(bytes("governance admin"));
        wrapper.checkGovernanceCode(a);
    }

    function test_checkGovernanceCode_refusesACodelessOwner() public {
        VifiGovernance.Appointment memory a = _codedAppointment();
        a.owner = makeAddr("eoa owner");
        vm.expectRevert(bytes("governance owner"));
        wrapper.checkGovernanceCode(a);
    }

    function test_checkGovernanceCode_refusesACodelessGuardian() public {
        VifiGovernance.Appointment memory a = _codedAppointment();
        a.guardian = makeAddr("eoa guardian");
        vm.expectRevert(bytes("governance guardian"));
        wrapper.checkGovernanceCode(a);
    }

    /// @dev An EIP-7702 delegation gives a key code, and it stays a key.
    function test_checkGovernanceCode_refusesADelegatedKey() public {
        VifiGovernance.Appointment memory a = _codedAppointment();
        a.guardian = makeAddr("delegated key");
        vm.etch(a.guardian, abi.encodePacked(hex"ef0100", supplied));
        vm.expectRevert(bytes("governance guardian"));
        wrapper.checkGovernanceCode(a);
    }

    /// @dev The Curator and the Allocator may be keys.
    function test_checkGovernanceCode_acceptsCodelessCuratorAllocator() public view {
        VifiGovernance.Appointment memory a = _codedAppointment();
        a.curator = address(0xC0);
        a.allocator = address(0xA1);
        wrapper.checkGovernanceCode(a);
    }

    function _codedAppointment() internal view returns (VifiGovernance.Appointment memory a) {
        a.admin = mapped;
        a.owner = supplied;
        a.curator = mapped;
        a.allocator = mapped;
        a.guardian = mapped;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    AYC admission params                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    uint256 internal constant GAS_CHAIN = 8453;
    address internal constant GAS_VENUE = 0xbeef0e0834849aCC03f0089F01f4F1Eeb06873C9;
    // The venue address in lowercase hex, as the row's key spells it
    string internal constant GAS_VENUE_KEY = "0xbeef0e0834849acc03f0089f01f4f1eeb06873c9";

    function _admission(string memory body) internal view returns (DataTypes.AdmissionParams memory) {
        return wrapper.admissionParams(body, GAS_CHAIN, GAS_VENUE);
    }

    function _gasRow(string memory readGas, string memory writeGas) internal pure returns (string memory) {
        return string.concat("\n[ayc.gas.8453.", GAS_VENUE_KEY, "]\nread_gas = ", readGas, "\nwrite_gas = ", writeGas);
    }

    function test_resolveAdmissionParams_readsQuotedUsdcCapAndZeroGainCeiling() public view {
        DataTypes.AdmissionParams memory params = _admission(
            string.concat(
                '[ayc]\nexposure_cap = "25000000000"\nmax_gain_bps = 0\nmax_gain_rate_bps = 2000\nmax_age = 1814400\nfreeze_window = 86400',
                _gasRow("300000", "730000")
            )
        );
        assertEq(params.exposureCap, 25_000e6);
        assertEq(params.maxGainBps, 0);
        assertEq(params.maxAge, 21 days);
        assertEq(params.freezeWindow, 1 days);
        assertEq(params.readGas, 300_000);
        assertEq(params.writeGas, 730_000);
    }

    function test_resolveAdmissionParams_acceptsZeroCapAndRefusesOutOfRangeGain() public {
        DataTypes.AdmissionParams memory params = _admission(
            string.concat(
                "[ayc]\nexposure_cap = 0\nmax_gain_bps = 10000\nmax_gain_rate_bps = 2000\nmax_age = 1814400\nfreeze_window = 0",
                _gasRow("300000", "730000")
            )
        );
        assertEq(params.exposureCap, 0);
        assertEq(params.maxGainBps, 10_000);
        vm.expectRevert(bytes("max_gain_bps"));
        _admission("[ayc]\nexposure_cap = 0\nmax_gain_bps = 10001\nmax_gain_rate_bps = 2000\nmax_age = 1814400");
    }

    function test_resolveAdmissionParams_acceptsMaxAgeBounds() public view {
        string memory row = _gasRow("300000", "730000");
        DataTypes.AdmissionParams memory minimum = _admission(
            string.concat(
                "[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_gain_rate_bps = 2000\nmax_age = 86400\nfreeze_window = 0",
                row
            )
        );
        DataTypes.AdmissionParams memory maximum = _admission(
            string.concat(
                "[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_gain_rate_bps = 2000\nmax_age = 2592000\nfreeze_window = 0",
                row
            )
        );
        assertEq(minimum.maxAge, 1 days);
        assertEq(maximum.maxAge, 30 days);
    }

    function test_resolveAdmissionParams_refusesMaxAgeOutsideRange() public {
        vm.expectRevert(bytes("max_age"));
        _admission("[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_gain_rate_bps = 2000\nmax_age = 0");
        vm.expectRevert(bytes("max_age"));
        _admission("[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_gain_rate_bps = 2000\nmax_age = 86399");
        vm.expectRevert(bytes("max_age"));
        _admission("[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_gain_rate_bps = 2000\nmax_age = 2592001");
    }

    /// @dev The gas caps are read from the venue's row and refused outside the compiled range, at both ends
    function test_resolveAdmissionParams_readsAndRangeChecksTheGasCaps() public {
        string memory head =
            "[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_gain_rate_bps = 2000\nmax_age = 86400\nfreeze_window = 0";
        DataTypes.AdmissionParams memory top = _admission(string.concat(head, _gasRow("1200000", "3000000")));
        assertEq(top.readGas, AYC_READ_GAS_MAX);
        assertEq(top.writeGas, AYC_WRITE_GAS_MAX);
        DataTypes.AdmissionParams memory bottom = _admission(string.concat(head, _gasRow("50000", "150000")));
        assertEq(bottom.readGas, AYC_READ_GAS_MIN);
        assertEq(bottom.writeGas, AYC_WRITE_GAS_MIN);
        vm.expectRevert(bytes("read_gas"));
        _admission(string.concat(head, _gasRow("49999", "730000")));
        vm.expectRevert(bytes("read_gas"));
        _admission(string.concat(head, _gasRow("1200001", "730000")));
        vm.expectRevert(bytes("write_gas"));
        _admission(string.concat(head, _gasRow("300000", "149999")));
        vm.expectRevert(bytes("write_gas"));
        _admission(string.concat(head, _gasRow("300000", "3000001")));
    }

    /// @dev Each venue has its own row: two venues in one file resolve to their own caps, and a venue with no row,
    /// on this chain or another, is refused by name
    function test_resolveGas_eachVenueHasItsOwnRow() public {
        string memory toml = string.concat(
            _gasRow("300000", "730000"),
            "\n[ayc.gas.8453.0x5875eee11cf8398102fdad704c9e96607675467a]\nread_gas = 90000\nwrite_gas = 280000"
        );
        assertEq(wrapper.readGas(toml, GAS_CHAIN, GAS_VENUE), 300_000);
        assertEq(wrapper.writeGas(toml, GAS_CHAIN, GAS_VENUE), 730_000);
        address susds = 0x5875eEE11Cf8398102FdAd704C9E96607675467a;
        assertEq(wrapper.readGas(toml, GAS_CHAIN, susds), 90_000);
        assertEq(wrapper.writeGas(toml, GAS_CHAIN, susds), 280_000);
        vm.expectRevert(bytes("read_gas: no row for this venue"));
        wrapper.readGas(toml, GAS_CHAIN, address(0x1234));
        vm.expectRevert(bytes("write_gas: no row for this venue"));
        wrapper.writeGas(toml, GAS_CHAIN, address(0x1234));
        vm.expectRevert(bytes("read_gas: no row for this venue"));
        wrapper.readGas(toml, 84532, GAS_VENUE);
    }

    string internal constant SHARED =
        "[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_gain_rate_bps = 2000\nmax_age = 2592000\nfreeze_window = 604800";

    function _listingRow(string memory venueKey, string memory body) internal pure returns (string memory) {
        return string.concat("\n[ayc.listing.8453.", venueKey, "]\n", body);
    }

    /// @dev A venue's own listing row wins over the shared values, and the other listing values stay shared
    function test_resolveAdmissionParams_aListingRowOverridesTheMaxAgeAndTheFreezeWindow() public view {
        DataTypes.AdmissionParams memory params = _admission(
            string.concat(
                SHARED,
                _gasRow("300000", "730000"),
                _listingRow(GAS_VENUE_KEY, "max_age = 1814400\nfreeze_window = 345600")
            )
        );
        assertEq(params.maxAge, 21 days);
        assertEq(params.freezeWindow, 4 days);
        assertEq(params.maxGainBps, 2_000, "the gain ceiling is not read from the row");
        assertEq(params.exposureCap, 0, "nor is the cap");
    }

    /// @dev A row that names one key takes the shared value for the other
    function test_resolveAdmissionParams_aRowWithOneKeyTakesTheSharedValueForTheOther() public view {
        DataTypes.AdmissionParams memory onlyWindow = _admission(
            string.concat(SHARED, _gasRow("300000", "730000"), _listingRow(GAS_VENUE_KEY, "freeze_window = 345600"))
        );
        assertEq(onlyWindow.maxAge, 30 days);
        assertEq(onlyWindow.freezeWindow, 4 days);
        DataTypes.AdmissionParams memory onlyAge = _admission(
            string.concat(SHARED, _gasRow("300000", "730000"), _listingRow(GAS_VENUE_KEY, "max_age = 86400"))
        );
        assertEq(onlyAge.maxAge, 1 days);
        assertEq(onlyAge.freezeWindow, 7 days);
    }

    /// @dev Another venue's row, and the same venue's row on another chain, never apply
    function test_resolveAdmissionParams_anotherVenuesOrChainsRowDoesNotApply() public view {
        string memory body = "max_age = 86400\nfreeze_window = 345600";
        DataTypes.AdmissionParams memory otherVenue = _admission(
            string.concat(
                SHARED, _gasRow("300000", "730000"), _listingRow("0x5875eee11cf8398102fdad704c9e96607675467a", body)
            )
        );
        assertEq(otherVenue.maxAge, 30 days);
        assertEq(otherVenue.freezeWindow, 7 days);
        DataTypes.AdmissionParams memory otherChain = _admission(
            string.concat(SHARED, _gasRow("300000", "730000"), "\n[ayc.listing.84532.", GAS_VENUE_KEY, "]\n", body)
        );
        assertEq(otherChain.maxAge, 30 days);
        assertEq(otherChain.freezeWindow, 7 days);
    }

    /// @dev The compiled age range binds a row too
    function test_resolveAdmissionParams_aListingRowsMaxAgeIsRangeChecked() public {
        string memory gas = _gasRow("300000", "730000");
        vm.expectRevert(bytes("max_age"));
        _admission(string.concat(SHARED, gas, _listingRow(GAS_VENUE_KEY, "max_age = 2592001")));
        vm.expectRevert(bytes("max_age"));
        _admission(string.concat(SHARED, gas, _listingRow(GAS_VENUE_KEY, "max_age = 86399")));
    }

    function test_resolveAdmissionParams_refusesMissingCap() public {
        vm.expectRevert(bytes("vm.parseTomlString: path \".ayc.exposure_cap\" must return exactly one JSON value"));
        _admission("[ayc]\nmax_gain_bps = 2000\nmax_gain_rate_bps = 2000\nmax_age = 1814400");
    }

    /// @dev The gain rate is read from the shared table, checked against the compiled range at both ends, and a
    /// venue's own listing row wins over the shared value
    function test_resolveAdmissionParams_readsAndRangeChecksTheGainRate() public {
        string memory gas = _gasRow("300000", "730000");
        string memory head =
            "[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_age = 1814400\nfreeze_window = 0\nmax_gain_rate_bps = ";
        assertEq(_admission(string.concat(head, "2000", gas)).maxGainRateBps, 2_000);
        assertEq(_admission(string.concat(head, "1000", gas)).maxGainRateBps, AYC_GAIN_RATE_MIN_BPS);
        assertEq(_admission(string.concat(head, "5000", gas)).maxGainRateBps, AYC_GAIN_RATE_MAX_BPS);
        vm.expectRevert(bytes("max_gain_rate_bps"));
        _admission(string.concat(head, "999", gas));
        vm.expectRevert(bytes("max_gain_rate_bps"));
        _admission(string.concat(head, "5001", gas));
        vm.expectRevert(bytes("max_gain_rate_bps"));
        _admission(string.concat(head, "0", gas));
        string memory row = _listingRow(GAS_VENUE_KEY, "max_gain_rate_bps = 3000");
        assertEq(_admission(string.concat(head, "2000", gas, row)).maxGainRateBps, 3_000, "the venue's row wins");
        vm.expectRevert(bytes("max_gain_rate_bps"));
        _admission(string.concat(head, "2000", gas, _listingRow(GAS_VENUE_KEY, "max_gain_rate_bps = 5001")));
    }

    /// @dev A config with no gain rate is refused by name, not read as zero
    function test_resolveAdmissionParams_refusesAMissingGainRate() public {
        vm.expectRevert(bytes("vm.parseTomlString: path \".ayc.max_gain_rate_bps\" must return exactly one JSON value"));
        _admission(
            string.concat(
                "[ayc]\nexposure_cap = 0\nmax_gain_bps = 2000\nmax_age = 1814400\nfreeze_window = 0",
                _gasRow("300000", "730000")
            )
        );
    }

    /// @dev The committed config lists every launch venue at the ruled rate, 20% a year, inside the compiled range
    function test_configToml_everyLaunchVenueListsAtTheRuledGainRate() public view {
        string memory toml = vm.readFile("config.toml");
        assertEq(Deploy.resolveMaxGainRateBps(toml, GAS_CHAIN, Addresses.MORPHO_PRIME_USDC), 2_000);
        assertEq(Deploy.resolveMaxGainRateBps(toml, GAS_CHAIN, Addresses.SUSDS), 2_000);
    }

    /// @dev The committed rows: each launch venue's caps are twice its heaviest measured call rounded up to the next
    /// 10,000 (Prime at block 50,753,601: read 149,888, withdrawal 364,173; sUSDS at block 63,350,733: read 44,978,
    /// withdrawal 139,803), inside the compiled range
    function test_configToml_eachLaunchVenueHasTwiceItsMeasuredUse() public view {
        string memory toml = vm.readFile("config.toml");
        address prime = Addresses.MORPHO_PRIME_USDC;
        address susds = Addresses.SUSDS;
        assertEq(wrapper.readGas(toml, GAS_CHAIN, prime), _upTo10k(2 * 139_815));
        assertEq(wrapper.writeGas(toml, GAS_CHAIN, prime), _upTo10k(2 * 341_684));
        assertEq(wrapper.readGas(toml, GAS_CHAIN, susds), _upTo10k(2 * 34_749));
        assertEq(wrapper.writeGas(toml, GAS_CHAIN, susds), _upTo10k(2 * 129_137));
        assertEq(wrapper.readGas(toml, GAS_CHAIN, prime), 280_000);
        assertEq(wrapper.writeGas(toml, GAS_CHAIN, prime), 690_000);
        assertEq(wrapper.readGas(toml, GAS_CHAIN, susds), 70_000);
        assertEq(wrapper.writeGas(toml, GAS_CHAIN, susds), 260_000);
        // The Base Sepolia test venue is listed there too
        wrapper.readGas(toml, 84532, 0x8d54c28C9bC204456c54C33e7e0304e1Ab0EbfC5);
    }

    /// @dev A week is the least a mainnet upgrade can wait. Another chain may be shorter, so it can be rehearsed
    function test_resolveUpgradeDelay_holdsTheMainnetFloor() public {
        assertEq(wrapper.upgradeDelay("[upgrade.8453]\ndelay = \"604800\"\n", 8453), 7 days);
        assertEq(wrapper.upgradeDelay("[upgrade.84532]\ndelay = \"3600\"\n", 84532), 1 hours);
        assertEq(wrapper.upgradeDelay(vm.readFile("config.toml"), 8453), 7 days, "the committed mainnet delay");
        vm.expectRevert(bytes("upgradeDelay"));
        wrapper.upgradeDelay("[upgrade.8453]\ndelay = \"604799\"\n", 8453);
    }

    function _upTo10k(uint256 x) internal pure returns (uint256) {
        return (x + 9_999) / 10_000 * 10_000;
    }
}
