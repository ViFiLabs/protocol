// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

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
