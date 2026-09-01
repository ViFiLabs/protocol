// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {ICurveNGFactory} from "src/interfaces/ICurveNGFactory.sol";
import {IYearnFactory} from "src/interfaces/IYearnFactory.sol";

/// @dev Read-back only. Task 7 owns the full `src/interfaces/ICurvePool.sol` for the
/// deploy-and-seed flow; this probe needs nothing beyond the deployed pool's own answer
/// to `fee()`, so it stays file-local rather than pre-empting that file.
interface ICurvePoolFee {
    function fee() external view returns (uint256);
}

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
            // The call not reverting only proves the argument was accepted, not that the
            // factory stored it verbatim - an ordinary AMM guard would clamp a zero fee to
            // a floor rather than reject it. Read the deployed pool's own fee() back; that
            // is the contract's actual answer (DESIGN.md's evidentiary bar), not a
            // documentation claim about what the argument was supposed to do.
            uint256 storedFee = ICurvePoolFee(pool).fee();
            emit log_named_uint("curve zero-fee pool fee()", storedFee);
            assertEq(storedFee, 0, "factory clamped the zero fee instead of storing it");
        } catch (bytes memory reason) {
            emit log("curve REFUSED fee=0; fall back to 1 bps and record it in DESIGN.md");
            emit log_named_bytes("revert reason (raw)", reason);
            // A bare `catch {}` would swallow this and prove nothing about *why* it
            // reverted; decode the standard `Error(string)` payload when present so
            // the log states the factory's own reason, not just "it reverted".
            if (reason.length >= 4) {
                bytes4 selector;
                // forge-lint: disable-next-line(unsafe-typecast) , reads the leading 4 bytes of a length-checked (>=4) array; nothing here can truncate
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
