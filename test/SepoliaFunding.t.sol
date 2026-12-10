// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ORACLE_RATE_CEILING, ORACLE_RATE_FLOOR} from "src/oracle/OracleGateStorage.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the funding helpers and the genesis
/// maths are reached through this thin wrapper.
contract SepoliaFundingWrapper {
    function fiatStarter(string memory toml) external view returns (uint256) {
        return Deploy.sepoliaFiatStarter(toml);
    }

    function wF(uint256 provisionWad, uint256 oR, uint256 iR, uint256 zeta) external pure returns (uint256) {
        return GenesisMath.construct(provisionWad, oR, iR, zeta).wF;
    }
}

/// @notice What the Base Sepolia mock deploy mints to the deployer, so the runbook funds the LP account and
/// the Issuer by plain transfer and `approve-issuer` mints nothing. No fork, no RPC.
contract SepoliaFundingTest is Test {
    /// @dev The fixed amount `PrepareSepoliaFiat` minted before the mint was sized from the file: one
    /// million whole units, at the token's own decimals.
    uint256 internal constant OLD_FIAT_STARTER_UNITS = 1_000_000;
    /// @dev The core keeps `navL() / 100` of the float as its buffer floor, so the float must clear the draws
    /// by this factor: 100 / 99.
    uint256 internal constant BUFFER_FLOOR_DENOMINATOR = 100;
    uint256 internal constant BUFFER_FLOOR_NUMERATOR = 99;
    uint256 internal constant BPS = 10_000;

    string[4] internal files =
        ["config/ngn.config.toml", "config/cop.config.toml", "config/ttd.config.toml", "config/ars.config.toml"];

    SepoliaFundingWrapper internal wrapper;

    function setUp() public {
        wrapper = new SepoliaFundingWrapper();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           USDC                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_sepoliaUsdcStarter_isTheFloatTheStakesAndThePoolManager() public pure {
        assertEq(
            Deploy.sepoliaUsdcStarter(),
            Deploy.SEPOLIA_FLOAT_USDC + Deploy.SEPOLIA_ISSUER_STAKES_USDC + Deploy.SEPOLIA_POOL_MANAGER_USDC,
            "sum of the three parts"
        );
        assertEq(Deploy.sepoliaUsdcStarter(), 1_643_500e6, "the figure the runbook quotes");
    }

    /// @dev Drift guard: the stakes figure is the Issuers' 10% of the four shipped provisions.
    function test_sepoliaIssuerStakes_areTheShippedIssuerSharesOfTheProvisions() public view {
        uint256 stakes;
        for (uint256 i = 0; i < files.length; i++) {
            stakes += GenesisMath.issuerUsdc(_provision(files[i]));
        }
        assertEq(Deploy.SEPOLIA_ISSUER_STAKES_USDC, stakes, "four Issuer stakes");
    }

    /// @dev Drift guard: the float figure clears the four float legs after the vault's entry fee and the
    /// core's buffer floor, the least the four admissions can run from.
    function test_sepoliaFloat_coversTheFourFloatLegsAfterTheEntryFeeAndTheBufferFloor() public view {
        uint256 floatLegs;
        for (uint256 i = 0; i < files.length; i++) {
            uint256 provision = _provision(files[i]);
            floatLegs += provision - GenesisMath.issuerUsdc(provision);
        }
        (uint16 entryBps,,,) = Deploy.vaultFees(vm.readFile("config.toml"));
        uint256 least = Math.mulDiv(
            floatLegs * BUFFER_FLOOR_DENOMINATOR, BPS, BUFFER_FLOOR_NUMERATOR * (BPS - entryBps), Math.Rounding.Ceil
        );
        assertEq(floatLegs, 571_500e6, "the four float legs");
        assertGe(Deploy.SEPOLIA_FLOAT_USDC, least, "float covers the least");
        assertLt(Deploy.SEPOLIA_FLOAT_USDC - least, 2_000e6, "and is not a loose round-up");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fiat                              */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Every shipped currency: the mint covers the Issuer's seed at the file's own premium, and stays
    /// within twice of it. NGN, COP and ARS are the three the old fixed million units fell short of.
    function test_sepoliaFiatStarter_coversTheSeedOfEveryShippedCurrency() public {
        bool[4] memory oldWasShort = [true, true, false, true];
        for (uint256 i = 0; i < files.length; i++) {
            string memory toml = vm.readFile(files[i]);
            (,, uint8 decimals) = Deploy.resolveRwaFiatMeta(toml);
            uint256 seed = _seedAtFilePremium(toml);
            uint256 starter = wrapper.fiatStarter(toml);
            emit log_named_string("currency file", files[i]);
            emit log_named_uint("seed (raw)", seed);
            emit log_named_uint("mint (raw)", starter);
            assertGe(starter, seed, files[i]);
            assertLt(starter, 2 * seed, "the mint is not a loose round-up");
            assertEq(OLD_FIAT_STARTER_UNITS * 10 ** decimals < seed, oldWasShort[i], "the old fixed amount");
        }
    }

    /// @dev The premium lives in `[currency.<chainId>]`, which the Step 0 bootstrap file may not have yet.
    function test_sepoliaFiatStarter_needsNoPremiumAndNoChainTable() public view {
        string memory full = vm.readFile("config/ngn.config.toml");
        string memory bootstrap = string.concat(
            "[currency.rwaFiat]\nname = \"cNGN\"\nsymbol = \"cNGN\"\ndecimals = 6\n",
            "[currency.genesis]\nprovision = 100_000_000_000\nbuffer = \"500000000000000000\"\n",
            "[zk_oracle]\ngenesis_rate = \"1329000000000000000000\"\n"
        );
        assertEq(wrapper.fiatStarter(bootstrap), wrapper.fiatStarter(full), "the same figure without the table");
    }

    /// @dev The figure at the largest premium genesis accepts: 100,000 USDC, buffer 0.5, rate 1,329. The
    /// rate ceiling is 2 * 1,329 * 0.5 / 0.6 = 2,215, and the seed is 0.1 * 100,000 * 2,215 = 22,150,000.
    function test_sepoliaFiatStarter_ngnIsTheSeedAtTheLargestPremium() public view {
        assertEq(wrapper.fiatStarter(vm.readFile("config/ngn.config.toml")), 22_150_000e6, "NGN");
    }

    /// @dev The edge is sharp for NGN: genesis accepts a premium of exactly 886 and refuses one wei more, and
    /// the mint is the seed at that premium.
    function test_sepoliaFiatStarter_ngnEdgeIsAcceptedAndOneWeiMoreIsRefused() public {
        uint256 provisionWad = 100_000e6 * USDC_TO_WAD;
        uint256 seedAtEdge = Math.ceilDiv(wrapper.wF(provisionWad, 1_329e18, 886e18, 0.5e18), 1e12);
        assertEq(
            seedAtEdge, wrapper.fiatStarter(vm.readFile("config/ngn.config.toml")), "the mint is the seed at the edge"
        );
        vm.expectPartialRevert(Errors.GenesisMath__Infeasible.selector);
        wrapper.wF(provisionWad, 1_329e18, 886e18 + 1, 0.5e18);
    }

    function test_sepoliaFiatStarter_refusesAGenesisRateOutsideTheGateRange() public {
        vm.expectRevert(bytes("genesis_rate range"));
        wrapper.fiatStarter(_toml(6, 100_000e6, 0.5e18, ORACLE_RATE_FLOOR));
        vm.expectRevert(bytes("genesis_rate range"));
        wrapper.fiatStarter(_toml(6, 100_000e6, 0.5e18, ORACLE_RATE_CEILING));
    }

    function test_sepoliaFiatStarter_refusesABufferAtOrAboveOne() public {
        vm.expectRevert(bytes("buffer"));
        wrapper.fiatStarter(_toml(6, 100_000e6, 1e18, 1_329e18));
    }

    function test_sepoliaFiatStarter_refusesDecimalsOutsideOneToEighteen() public {
        vm.expectRevert(bytes("fiat decimals"));
        wrapper.fiatStarter(_toml(0, 100_000e6, 0.5e18, 1_329e18));
        vm.expectRevert(bytes("fiat decimals"));
        wrapper.fiatStarter(_toml(19, 100_000e6, 0.5e18, 1_329e18));
    }

    /// @dev For any currency file, the mint covers the Issuer's seed at every premium the genesis maths
    /// accepts, at any width.
    function testFuzz_sepoliaFiatStarter_coversTheSeedAtEveryAcceptedPremium(
        uint8 decimalsSeed,
        uint256 provision,
        uint256 buffer,
        uint256 genesisRate,
        uint256 premium
    ) public view {
        uint8 decimals = uint8(bound(decimalsSeed, 1, 18));
        provision = bound(provision, 1e6, 1e15);
        buffer = bound(buffer, 0, 0.95e18);
        genesisRate = bound(genesisRate, ORACLE_RATE_FLOOR + 1, ORACLE_RATE_CEILING - 1);
        // The premium runs from one wei up to well past the accepted ceiling, so the refused region is covered too.
        premium = bound(premium, 1, 3 * genesisRate);

        uint256 starter = wrapper.fiatStarter(_toml(decimals, provision, buffer, genesisRate));
        try wrapper.wF(provision * USDC_TO_WAD, genesisRate, premium, buffer) returns (uint256 wF) {
            assertGe(starter, Math.ceilDiv(wF, 10 ** (18 - decimals)), "the mint covers the seed");
        } catch {
            // Genesis refuses this premium, so no seed exists to cover.
        }
    }

    /// @dev The same claim a few wei either side of the largest premium, where a rounding step in the
    /// genesis maths could let through a seed the mint does not cover.
    function testFuzz_sepoliaFiatStarter_coversTheSeedAtTheEdgeOfTheAcceptedPremium(
        uint8 decimalsSeed,
        uint256 provision,
        uint256 buffer,
        uint256 genesisRate,
        uint256 offset
    ) public view {
        uint8 decimals = uint8(bound(decimalsSeed, 1, 18));
        provision = bound(provision, 1e6, 1e15);
        // Above a buffer of 0.9 no premium is accepted at all, so there is no edge to test.
        buffer = bound(buffer, 0, 0.85e18);
        genesisRate = bound(genesisRate, ORACLE_RATE_FLOOR + 1, ORACLE_RATE_CEILING - 1);
        uint256 oneMinusBuffer = GenesisMath.WAD - buffer;
        uint256 premiumEdge =
            Math.mulDiv(2 * genesisRate, oneMinusBuffer, oneMinusBuffer + GenesisMath.IOTA) - genesisRate;
        uint256 premium = premiumEdge - 8 + bound(offset, 0, 16);

        uint256 starter = wrapper.fiatStarter(_toml(decimals, provision, buffer, genesisRate));
        try wrapper.wF(provision * USDC_TO_WAD, genesisRate, premium, buffer) returns (uint256 wF) {
            assertGe(starter, Math.ceilDiv(wF, 10 ** (18 - decimals)), "the mint covers the seed at the edge");
        } catch {
            // Genesis refuses this premium, so no seed exists to cover.
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _provision(string memory path) internal view returns (uint256) {
        return
            Deploy.resolveCurrency(vm.readFile(path), Addresses.BASE_SEPOLIA, address(1), address(2), address(3))
            .provision;
    }

    /// @dev The Issuer's seed at the file's own premium and `genesis_rate`, as `approve-issuer` sizes it,
    /// with the token's width taken from the file instead of a live read.
    function _seedAtFilePremium(string memory toml) internal view returns (uint256) {
        (,, uint8 decimals) = Deploy.resolveRwaFiatMeta(toml);
        Deploy.ZkOracleParams memory oracle = Deploy.resolveZkOracle(toml);
        ViFiFactory.CurrencyParams memory p =
            Deploy.resolveCurrency(toml, Addresses.BASE_SEPOLIA, address(1), address(2), address(3));
        uint256 wF = GenesisMath.construct(p.provision * USDC_TO_WAD, oracle.genesisRate, p.premium, p.buffer).wF;
        return Math.ceilDiv(wF, 10 ** (18 - decimals));
    }

    /// @dev The four fields `sepoliaFiatStarter` reads, in a currency file.
    function _toml(uint8 decimals, uint256 provision, uint256 buffer, uint256 genesisRate)
        internal
        pure
        returns (string memory)
    {
        return string.concat(
            "[currency.rwaFiat]\nname = \"cX\"\nsymbol = \"cX\"\ndecimals = ",
            vm.toString(uint256(decimals)),
            "\n[currency.genesis]\nprovision = \"",
            vm.toString(provision),
            "\"\nbuffer = \"",
            vm.toString(buffer),
            "\"\n[zk_oracle]\ngenesis_rate = \"",
            vm.toString(genesisRate),
            "\"\n"
        );
    }
}
