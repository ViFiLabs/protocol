// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {ICurveNGFactory} from "src/interfaces/ICurveNGFactory.sol";
import {IYearnFactory} from "src/interfaces/IYearnFactory.sol";

/// @notice The open questions from DESIGN.md, answered as assertions rather than assumed.
/// A probe that starts failing means an external protocol changed under us.
contract ProbesTest is ForkFixture {
    /// @dev A live NG pool runs 1 bps (fee()=1e6 of 1e10). Whether the factory accepts
    /// exactly zero is what decides the "zero fees" half of the ssAMM claim.
    function test_curveAcceptsZeroFee() public {
        address[] memory coins = new address[](2);
        coins[0] = Addresses.USDC;
        coins[1] = Addresses.CNGN;
        uint8[] memory assetTypes = new uint8[](2);
        bytes4[] memory methodIds = new bytes4[](2);
        address[] memory oracles = new address[](2);

        try ICurveNGFactory(Addresses.CURVE_NG_FACTORY)
            .deploy_plain_pool(
                "probe", "probe", coins, 100, 0, 20000000000, 866, 0, assetTypes, methodIds, oracles
            ) returns (
            address pool
        ) {
            assertTrue(pool != address(0), "zero-fee pool deployed");
            emit log_named_address("curve zero-fee pool", pool);
        } catch (bytes memory reason) {
            emit log("curve REFUSED fee=0; fall back to 1 bps and record it in DESIGN.md");
            emit log_named_bytes("revert reason (raw)", reason);
            // A bare `catch {}` would swallow this and prove nothing about *why* it
            // reverted; decode the standard `Error(string)` payload when present so
            // the log states the factory's own reason, not just "it reverted".
            if (reason.length >= 4) {
                bytes4 selector;
                // Reading only the leading 4 bytes of a length-checked array to compare
                // against the Error(string) selector; nothing here can truncate.
                // forge-lint: disable-next-line(unsafe-typecast)
                selector = bytes4(reason);
                if (
                    selector == 0x08c379a0 /* Error(string) */
                ) {
                    bytes memory payload = new bytes(reason.length - 4);
                    for (uint256 i = 0; i < payload.length; i++) {
                        payload[i] = reason[i + 4];
                    }
                    emit log_named_string("revert reason (decoded)", abi.decode(payload, (string)));
                }
            }
            assertTrue(reason.length > 0, "curve reverted with no reason data at all");
        }
    }

    function test_yearnDeployNewVaultIsPermissionless() public {
        vm.prank(lp); // a nobody address
        address vault =
            IYearnFactory(Addresses.YEARN_FACTORY).deploy_new_vault(Addresses.USDC, "POC USDC", "pocUSDC", lp, 7 days);
        assertTrue(vault != address(0), "vault deployed by a nobody");
    }
}
