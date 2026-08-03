// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {IMsgSender} from "src/interfaces/IMsgSender.sol";

/// @notice External execution and quoting surface for ViFi action plans.
interface IViFiRouter is IMsgSender {
    struct QuoteExactSingleParams {
        /// @dev Registered versioned currency id for the vFiat leg.
        bytes32 ccy;
        /// @dev Zero for the USDC boundary; otherwise the address-backed rwaFiat wrapper book key.
        bytes32 wrapper;
        /// @dev True for external-to-vFiat; false for vFiat-to-external.
        bool zeroForOne;
        /// @dev Exact input in native decimals for an external leg or 18d for a vFiat leg.
        uint256 exactAmount;
    }

    /**
     * @notice Executes an encoded action plan before its deadline.
     * @dev `unlockData` is `abi.encode(uint256[] actions, bytes[] params)`. External-token
     *      settlement pulls native-decimal tokens from the caller under a plain ERC-20 allowance
     *      to this router. Fee-on-transfer tokens credit only what reaches the core, so a nominal
     *      transfer can leave the plan unsettled and revert at lock close. Action inputs and
     *      recipients are caller-controlled; minimum-output and maximum-input bounds belong in
     *      the settlement actions.
     * @param unlockData The encoded actions and their one-to-one parameter blobs.
     * @param deadline The latest Unix timestamp at which execution may begin.
     */
    function execute(bytes calldata unlockData, uint256 deadline) external;

    /**
     * @notice Simulates one exact-input expansion, contraction, or wrapper-book swap.
     * @dev `wrapper == bytes32(0)` selects the USDC boundary; otherwise it selects a wrapper
     *      book. `zeroForOne` follows the protocol's `BalanceDelta` convention: true means the
     *      external leg into 18d vFiat. The call executes the same primitive dispatch as a real
     *      plan, reads the primitive's positive transient output delta, and reverts the entire
     *      core session with v4-periphery's `QuoteSwap` carrier. The outer entrypoint catches
     *      and decodes that carrier, so the ABI call returns normally while all simulated writes
     *      roll back. A genuine simulation failure bubbles wrapped in
     *      `QuoterRevert.UnexpectedRevertBytes` carrying the underlying revert data.
     *      It is intentionally not `view` because it enters the real state-changing path, and
     *      like upstream's quoter it is not gas efficient and should not be called on-chain.
     *      The result is deterministic only for the state and transaction context being simulated.
     *      Protocol state and transaction ordering may change before execution, so the quote is
     *      non-binding and MUST NOT be used as an oracle or guaranteed settlement amount.
     *      Execution plans should enforce `minAmount`, `maxAmount`, and a deadline.
     * @param params The currency, optional wrapper, direction, and exact input amount. External
     *        input is in that token's native decimals; vFiat input is 18d.
     * @return amountOut The simulated positive output delta: native decimals for an external
     *         output or 18d for vFiat.
     * @return gasEstimate The gas consumed by the whole simulated core session (unlock,
     *         callback, and revert unwind), upstream V4Quoter's measurement boundary.
     */
    function quoteExactInputSingle(QuoteExactSingleParams calldata params)
        external
        returns (uint256 amountOut, uint256 gasEstimate);

    /**
     * @notice Returns the core this immutable router opens and settles against.
     * @return The configured ViFiCore interface.
     */
    function core() external view returns (IViFiCore);

    /**
     * @notice Returns the external USDC token used by boundary expansion and contraction routing.
     * @return The configured USDC address.
     */
    function usdc() external view returns (address);
}
