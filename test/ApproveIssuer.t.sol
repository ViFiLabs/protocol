// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {MockFiat} from "src/mocks/MockFiat.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ApproveIssuer} from "script/interactions/ApproveIssuer.s.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the balance check is reached through
/// this thin wrapper.
contract IssuerBalanceWrapper {
    function check(address token, address issuer, uint256 amount) external view returns (uint256) {
        return Deploy.checkIssuerBalance(token, issuer, amount);
    }
}

/// @dev Reads back the calldata of an approval the script wrote.
contract ApprovalDecoder {
    function decode(bytes calldata data) external pure returns (bytes4 selector, address spender, uint256 amount) {
        selector = bytes4(data[:4]);
        (spender, amount) = abi.decode(data[4:], (address, uint256));
    }
}

/// @notice `approve-issuer` mints nothing, sends nothing and signs nothing: a short Issuer balance is refused
/// on every chain, an Issuer that is an account gets the two calls in a file, and an Issuer that is a Safe gets
/// a batch. No fork, no RPC.
/// @dev The script runs through its `run` entry on a currency file that is NGN's with the Issuer, the
/// rwaFiat and the currency name swapped for this test's own, so the Issuer is the test's address and the
/// files land under a name no real run uses.
contract ApproveIssuerTest is Test {
    /// @dev The NGN file's Base Sepolia `rwa`, replaced by this test's fiat mock.
    string internal constant NGN_SEPOLIA_RWA = "0x40177725C6a68f33F483D1D702aC4aA6A9c0BFa2";
    /// @dev The NGN file's Base Sepolia `issuer`, replaced by this test's Issuer.
    string internal constant NGN_SEPOLIA_ISSUER = "0x8f147BBB6DD8Bea7afB32B2E78075aCA5b22f617";
    /// @dev The NGN file's `[currency.8453]` table up to its `issuer` value, which a test points at another
    /// Issuer to show the run reads its own chain's table.
    string internal constant NGN_BASE_TABLE_HEAD =
        "[currency.8453]\nrwa = \"0x46C85152bFe9f96829aA94755D9f915F9B10EF5F\"\npremium = \"66450000000000000000\"\nissuer = \"";
    string internal constant NGN_BASE_TABLE =
        "[currency.8453]\nrwa = \"0x46C85152bFe9f96829aA94755D9f915F9B10EF5F\"\npremium = \"66450000000000000000\"\nissuer = \"0x10e04778986DC7B7D1fbDdC649952CeA0494Ba5a\"";
    uint256 internal constant UNLISTED_CHAIN = 31_337;

    /// @dev The NGN provision's Issuer stake: 10% of 100,000 USDC.
    uint256 internal constant STAKE = 10_000e6;

    ApproveIssuer internal approve;
    IssuerBalanceWrapper internal wrapper;
    ApprovalDecoder internal decoder;
    MockUSDC internal usdc;
    MockFiat internal fiat;
    address internal deployer = makeAddr("deploy key");
    address internal issuer = makeAddr("issuer");
    uint256 internal seed;

    function setUp() public {
        vm.chainId(Addresses.BASE_SEPOLIA);
        approve = new ApproveIssuer();
        wrapper = new IssuerBalanceWrapper();
        decoder = new ApprovalDecoder();
        usdc = new MockUSDC();
        fiat = new MockFiat("cNGN", "cNGN", 6);
        seed = Deploy.seedAmountAtGenesis(_config("APPROVETEST0", Addresses.BASE_SEPOLIA), Addresses.BASE_SEPOLIA);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The balance check                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_checkIssuerBalance_returnsTheBalanceWhenItCoversTheLeg() public {
        usdc.mint(issuer, STAKE);
        assertEq(wrapper.check(address(usdc), issuer, STAKE), STAKE, "exact balance");
        assertEq(wrapper.check(address(usdc), issuer, STAKE - 1), STAKE, "more than enough");
        assertEq(wrapper.check(address(usdc), issuer, 0), STAKE, "a zero leg");
    }

    function test_checkIssuerBalance_refusesOneRawUnitShort() public {
        usdc.mint(issuer, STAKE - 1);
        vm.expectRevert(bytes("issuer balance"));
        wrapper.check(address(usdc), issuer, STAKE);
    }

    function testFuzz_checkIssuerBalance_refusesExactlyWhenShort(uint256 balance, uint256 amount) public {
        balance = bound(balance, 0, type(uint128).max);
        usdc.mint(issuer, balance);
        if (balance < amount) {
            vm.expectRevert(bytes("issuer balance"));
            wrapper.check(address(usdc), issuer, amount);
        } else {
            assertEq(wrapper.check(address(usdc), issuer, amount), balance, "the balance read");
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   An Issuer that is an account             */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Base Sepolia mocks both legs and the script used to mint the shortfall there.
    function test_run_eoaIssuerWithNoUsdcIsRefusedOnBaseSepolia() public {
        _fundIssuer(0, seed);
        string memory path = _writeConfig("APPROVETEST1", issuer, Addresses.BASE_SEPOLIA);
        vm.prank(issuer);
        vm.expectRevert(bytes("issuer balance"));
        approve.run(path, address(usdc));
        assertEq(usdc.balanceOf(issuer), 0, "no USDC minted");
        assertEq(IERC20(address(usdc)).allowance(issuer, Addresses.PERMIT2), 0, "nothing approved");
    }

    function test_run_eoaIssuerOneRawUnitShortOfTheSeedIsRefusedOnBaseSepolia() public {
        _fundIssuer(STAKE, seed - 1);
        string memory path = _writeConfig("APPROVETEST2", issuer, Addresses.BASE_SEPOLIA);
        vm.prank(issuer);
        vm.expectRevert(bytes("issuer balance"));
        approve.run(path, address(usdc));
        assertEq(fiat.balanceOf(issuer), seed - 1, "no fiat minted");
        assertEq(fiat.totalSupply(), seed - 1, "supply unchanged");
    }

    function test_run_eoaIssuerIsRefusedOnAnUnlistedChainToo() public {
        vm.chainId(UNLISTED_CHAIN);
        _fundIssuer(STAKE - 1, seed);
        string memory path = _writeConfig("APPROVETEST3", issuer, UNLISTED_CHAIN);
        vm.prank(issuer);
        vm.expectRevert(bytes("issuer balance"));
        approve.run(path, address(usdc));
    }

    /// @dev A funded account Issuer gets a file with the two exact approvals, in order, and nothing is sent:
    /// both allowances stay zero and no Safe batch is written. Any caller can run it, since it signs nothing.
    function test_run_eoaIssuerFundedByTransferGetsTheTwoCallsInAFileAndNothingIsSent() public {
        _fundIssuer(STAKE, seed);
        string memory path = _writeConfig("APPROVETEST4", issuer, Addresses.BASE_SEPOLIA);
        approve.run(path, address(usdc));

        assertEq(IERC20(address(usdc)).allowance(issuer, Addresses.PERMIT2), 0, "no USDC approved");
        assertEq(IERC20(address(fiat)).allowance(issuer, Addresses.PERMIT2), 0, "no fiat approved");
        assertEq(usdc.totalSupply(), STAKE, "no USDC minted");
        assertEq(fiat.totalSupply(), seed, "no fiat minted");
        assertFalse(vm.exists(_batchPath("approvetest4", Addresses.BASE_SEPOLIA)), "no Safe batch for an account");

        string memory json = vm.readFile(_callsPath("approvetest4", Addresses.BASE_SEPOLIA));
        assertEq(vm.parseJsonString(json, ".chainId"), vm.toString(Addresses.BASE_SEPOLIA), "the chain");
        assertEq(vm.parseJsonAddress(json, ".issuer"), issuer, "the Issuer that sends them");
        assertFalse(vm.keyExistsJson(json, ".transactions[2]"), "two calls and no third");
        assertEq(vm.parseJsonAddress(json, ".transactions[0].to"), address(usdc), "first call is the USDC");
        assertEq(vm.parseJsonAddress(json, ".transactions[1].to"), address(fiat), "second call is the fiat");
        assertEq(vm.parseJsonString(json, ".transactions[0].value"), "0", "no ETH in the first call");
        assertEq(vm.parseJsonString(json, ".transactions[1].value"), "0", "no ETH in the second call");

        (bytes4 selector, address spender, uint256 amount) =
            decoder.decode(vm.parseJsonBytes(json, ".transactions[0].data"));
        assertEq(selector, IERC20.approve.selector, "USDC call is an approve");
        assertEq(spender, Addresses.PERMIT2, "to Permit2");
        assertEq(amount, STAKE, "for exactly the stake");
        (selector, spender, amount) = decoder.decode(vm.parseJsonBytes(json, ".transactions[1].data"));
        assertEq(selector, IERC20.approve.selector, "fiat call is an approve");
        assertEq(spender, Addresses.PERMIT2, "to Permit2");
        assertEq(amount, seed, "for exactly the seed");
    }

    /// @dev The file is the same whoever runs the script: no key is loaded, so a caller that is not the Issuer
    /// writes the Issuer's calls too.
    function test_run_eoaIssuerCallsDoNotDependOnTheCaller() public {
        _fundIssuer(STAKE, seed);
        string memory path = _writeConfig("APPROVETEST9", issuer, Addresses.BASE_SEPOLIA);
        vm.prank(makeAddr("operator"));
        approve.run(path, address(usdc));
        string memory json = vm.readFile(_callsPath("approvetest9", Addresses.BASE_SEPOLIA));
        assertEq(vm.parseJsonAddress(json, ".issuer"), issuer, "the Issuer is the file's, not the caller's");
        assertEq(
            vm.parseJsonBytes(json, ".transactions[0].data"),
            abi.encodeCall(IERC20.approve, (Addresses.PERMIT2, STAKE)),
            "USDC approval of the stake"
        );
        assertEq(
            vm.parseJsonBytes(json, ".transactions[1].data"),
            abi.encodeCall(IERC20.approve, (Addresses.PERMIT2, seed)),
            "fiat approval of the seed"
        );
    }

    /// @dev A short balance writes no file for an account Issuer either.
    function test_run_eoaIssuerShortOfTheStakeWritesNoCalls() public {
        _fundIssuer(STAKE - 1, seed);
        string memory path = _writeConfig("APPROVETEST10", issuer, Addresses.BASE_SEPOLIA);
        vm.expectRevert(bytes("issuer balance"));
        approve.run(path, address(usdc));
        assertFalse(vm.exists(_callsPath("approvetest10", Addresses.BASE_SEPOLIA)), "no calls written");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      An Issuer that is a Safe              */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_run_safeIssuerWithNoFiatIsRefusedOnBaseSepoliaAndWritesNoBatch() public {
        address safe = _safeIssuer();
        _fundIssuerAt(safe, STAKE, 0);
        string memory path = _writeConfig("APPROVETEST5", safe, Addresses.BASE_SEPOLIA);
        vm.expectRevert(bytes("issuer balance"));
        approve.run(path, address(usdc));
        assertFalse(vm.exists(_batchPath("approvetest5", Addresses.BASE_SEPOLIA)), "no batch written");
    }

    function test_run_safeIssuerOneRawUnitShortOfTheStakeIsRefused() public {
        address safe = _safeIssuer();
        _fundIssuerAt(safe, STAKE - 1, seed);
        string memory path = _writeConfig("APPROVETEST6", safe, Addresses.BASE_SEPOLIA);
        vm.expectRevert(bytes("issuer balance"));
        approve.run(path, address(usdc));
        assertFalse(vm.exists(_batchPath("approvetest6", Addresses.BASE_SEPOLIA)), "no batch written");
    }

    /// @dev A funded Safe gets exactly two calls, the two Permit2 approvals, and no mint.
    function test_run_safeIssuerFundedByTransferGetsTheTwoApprovalsAndNoMint() public {
        address safe = _safeIssuer();
        _fundIssuerAt(safe, STAKE, seed);
        string memory path = _writeConfig("APPROVETEST7", safe, Addresses.BASE_SEPOLIA);
        approve.run(path, address(usdc));

        string memory json = vm.readFile(_batchPath("approvetest7", Addresses.BASE_SEPOLIA));
        assertTrue(vm.keyExistsJson(json, ".transactions[1]"), "a second call");
        assertFalse(vm.keyExistsJson(json, ".transactions[2]"), "and no third");
        assertEq(vm.parseJsonAddress(json, ".transactions[0].to"), address(usdc), "first call is the USDC");
        assertEq(vm.parseJsonAddress(json, ".transactions[1].to"), address(fiat), "second call is the fiat");
        assertEq(
            vm.parseJsonBytes(json, ".transactions[0].data"),
            abi.encodeCall(IERC20.approve, (Addresses.PERMIT2, STAKE)),
            "USDC approval of the stake"
        );
        assertEq(
            vm.parseJsonBytes(json, ".transactions[1].data"),
            abi.encodeCall(IERC20.approve, (Addresses.PERMIT2, seed)),
            "fiat approval of the seed"
        );
        assertEq(usdc.totalSupply(), STAKE, "no USDC minted");
        assertEq(fiat.totalSupply(), seed, "no fiat minted");
        assertFalse(vm.exists(_callsPath("approvetest7", Addresses.BASE_SEPOLIA)), "no calls file for a Safe");
    }

    /// @dev The file names a different Issuer on Base mainnet. The run on another chain acts for its own chain's
    /// Issuer: the funded Safe gets its batch, and the unfunded account named for Base mainnet is never read.
    function test_run_actsForTheIssuerOfTheRunChainOnly() public {
        vm.chainId(UNLISTED_CHAIN);
        address safe = _safeIssuer();
        address mainnetIssuer = makeAddr("mainnet issuer");
        _fundIssuerAt(safe, STAKE, seed);
        string memory path = _writeConfig("APPROVETEST8", safe, mainnetIssuer, UNLISTED_CHAIN);
        string memory toml = vm.readFile(path);
        assertEq(vm.parseTomlAddress(toml, ".currency.8453.issuer"), mainnetIssuer, "mainnet table names its own");
        assertEq(vm.parseTomlAddress(toml, string.concat(".currency.", vm.toString(UNLISTED_CHAIN), ".issuer")), safe);

        approve.run(path, address(usdc));

        string memory json = vm.readFile(_batchPath("approvetest8", UNLISTED_CHAIN));
        assertEq(vm.parseJsonAddress(json, ".meta.createdFromSafeAddress"), safe, "the batch is the run chain's Issuer");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The runbook's funding: the deploy key holds the step 0 mint and transfers each leg to the Issuer.
    function _fundIssuer(uint256 stake, uint256 fiatSeed) internal {
        _fundIssuerAt(issuer, stake, fiatSeed);
    }

    function _fundIssuerAt(address to, uint256 stake, uint256 fiatSeed) internal {
        usdc.mint(deployer, stake);
        fiat.mint(deployer, fiatSeed);
        vm.startPrank(deployer);
        assertTrue(IERC20(address(usdc)).transfer(to, stake), "USDC transfer");
        assertTrue(IERC20(address(fiat)).transfer(to, fiatSeed), "fiat transfer");
        vm.stopPrank();
    }

    /// @dev A contract at an address of its own, so the script takes its Safe path.
    function _safeIssuer() internal returns (address safe) {
        safe = makeAddr("issuer safe");
        vm.etch(safe, address(wrapper).code);
    }

    /// @dev NGN's file for `chainId` with this test's Issuer, fiat and currency name, written under `output/`
    /// and returned by path. One file per `name`, so parallel tests never share one. A batch an earlier run
    /// left under this name is removed, so a test that expects none cannot read a stale one.
    function _writeConfig(string memory name, address issuer_, uint256 chainId) internal returns (string memory path) {
        path = _writeConfig(name, issuer_, issuer_, chainId);
    }

    /// @dev As above, with `mainnetIssuer` named in the file's `[currency.8453]` table.
    function _writeConfig(string memory name, address issuer_, address mainnetIssuer, uint256 chainId)
        internal
        returns (string memory path)
    {
        vm.createDir("output", true);
        string memory batch = _batchPath(vm.toLowercase(name), chainId);
        if (vm.exists(batch)) vm.removeFile(batch);
        string memory calls = _callsPath(vm.toLowercase(name), chainId);
        if (vm.exists(calls)) vm.removeFile(calls);
        path = string.concat("output/test-approve-issuer-", name, ".toml");
        vm.writeFile(path, _config(name, issuer_, mainnetIssuer, chainId));
    }

    function _config(string memory name, uint256 chainId) internal view returns (string memory) {
        return _config(name, issuer, issuer, chainId);
    }

    function _config(string memory name, address issuer_, address mainnetIssuer, uint256 chainId)
        internal
        view
        returns (string memory text)
    {
        text = vm.readFile("config/ngn.config.toml");
        text = vm.replace(text, NGN_BASE_TABLE, string.concat(NGN_BASE_TABLE_HEAD, vm.toString(mainnetIssuer), "\""));
        text = vm.replace(text, NGN_SEPOLIA_RWA, vm.toString(address(fiat)));
        text = vm.replace(text, NGN_SEPOLIA_ISSUER, vm.toString(issuer_));
        text = vm.replace(text, "currency_name = \"NGN\"", string.concat("currency_name = \"", name, "\""));
        if (chainId != Addresses.BASE_SEPOLIA) {
            text = vm.replace(text, "[currency.84532]", string.concat("[currency.", vm.toString(chainId), "]"));
        }
    }

    function _batchPath(string memory lowerName, uint256 chainId) internal pure returns (string memory) {
        return string.concat("output/safe/", vm.toString(chainId), "/", lowerName, "-approve-permit2.issuer.json");
    }

    function _callsPath(string memory lowerName, uint256 chainId) internal pure returns (string memory) {
        return string.concat("output/issuer/", vm.toString(chainId), "/", lowerName, "-approve-permit2.json");
    }
}
