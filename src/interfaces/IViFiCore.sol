// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Currency} from "v4-core/src/types/Currency.sol";

interface IViFiCore {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Event Definitions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Emitted once, at construction, recording the governance address the core is bound to.
     * @param governance The address that will administer the protocol.
     */
    event Deployed(address indexed governance);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              Settlement ( delta clearing, spec 2.1 )       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice Snapshots the core's balance of an external token ahead of a transfer-in settle.
     * @dev External tokens only (USDC, rwaFiat wrappers); vFiat has no token to sync. Ungated
     *      and v4-verbatim by design: it writes only the transient synced-token pair, which dies
     *      with the transaction, so an out-of-session call is a harmless no-op rather than a
     *      threat. The v4 address(0) reset path is stripped - ViFiCore holds no native currency,
     *      so there is no native leg to reset toward.
     * @param currency The external token to snapshot, as v4's address-backed Currency.
     */
    function sync(Currency currency) external;

    /**
     * @notice Pays what the caller owes in the synced external token: credits the balance
     *         received since `sync` against the caller's negative delta.
     * @dev Session-gated (`onlyWhenUnlocked`): `_accountDelta` beneath it is ungated internal
     *      machinery, so this verb is the session boundary. Non-payable, unlike v4 - the native
     *      paths are stripped (spec 2.1) and a settle with no synced token reverts
     *      `VFC__TokenNotSynced`. Amounts are the token's NATIVE decimals (USDC 6d, rwaFiat d_i;
     *      spec 6.6) - no scaling happens here. The credit is the measured balance diff, so a
     *      fee-on-transfer token credits what arrived, not what was sent: senders of such tokens
     *      bear the fee themselves.
     * @return paid The balance diff credited, native decimals. Positive delta to msg.sender.
     */
    function settle() external returns (uint256 paid);

    /**
     * @notice Transfers out what the caller is owed in an external token.
     * @dev Session-gated (`onlyWhenUnlocked`); this verb is the session boundary over the
     *      ungated `_accountDelta`. External tokens only: a vFiat credit is realized by `mint`,
     *      never by transfer, and the type wall enforces it - this key derives from a 160-bit
     *      address, disjoint from every versioned vFiat id. Native decimals (spec 6.6). The
     *      debit books BEFORE the transfer (FRE-PI), so a reentrant callback observes the
     *      reduced delta; over-taking reverts the session at the close-assert if not repaid.
     * @param currency The external token to pay out.
     * @param to The recipient of the transfer.
     * @param amount The amount to pay out, native decimals; debits msg.sender's delta.
     */
    function take(Currency currency, address to, uint256 amount) external;

    /**
     * @notice Discharges a negative vFiat delta by burning the holder's ERC-6909 claim.
     * @dev The vFiat analog of `settle`; session-gated (`onlyWhenUnlocked`), the session
     *      boundary over the ungated `_accountDelta`. Burns under the 6909 allowance/operator
     *      surface (spec 6.3): burning from an account other than msg.sender requires that
     *      account's approval of msg.sender; the credit lands on msg.sender (the router), the
     *      claim leaves `from` - v4's exact target map. Books the holdings pair down (`wF`
     *      aggregate here, `wTknF` leaf in `_burn`; spec 5.1 write-map fn.3) and touches the
     *      currency for the close-assert: a session can span currencies no entry point can
     *      enumerate upfront, so the touched set builds per write. Amounts are 18d vFiat.
     * @param ccy The versioned currency id (spec 6.4 key space; 6909 id = uint256(ccy)).
     * @param from The claim holder burned from, under 6909 authorization.
     * @param amount The vFiat burned, 18d; credits msg.sender's delta.
     */
    function burn(bytes32 ccy, address from, uint256 amount) external;

    /**
     * @notice Realizes a positive vFiat delta by minting the ERC-6909 claim.
     * @dev The vFiat analog of `take`; session-gated (`onlyWhenUnlocked`), the session
     *      boundary over the ungated `_accountDelta`. Mints only against msg.sender's existing
     *      positive delta - an unearned mint leaves the session unsettled and the close-assert
     *      rejects it, so no registered-currency guard is needed. Books the holdings pair up
     *      (`wF` here, `wTknF` in `_mint`) and touches the currency, as `burn`. The ERC20Proxy
     *      exposes the claim as an ERC-20 (spec 6.3). Amounts are 18d vFiat.
     * @param ccy The versioned currency id (spec 6.4 key space; 6909 id = uint256(ccy)).
     * @param to The recipient of the minted claim.
     * @param amount The vFiat minted, 18d; debits msg.sender's delta.
     */
    function mint(bytes32 ccy, address to, uint256 amount) external;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                 User facing Getter functions               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice The address permitted to administer the protocol.
     * @dev Fixed at construction and immutable thereafter: there is no rotation path, so handing
     *      governance to a new address requires a redeploy. Validated non-zero at construction, so
     *      this never returns the zero address.
     * @return The governance address.
     */
    function governance() external view returns (address);
}
