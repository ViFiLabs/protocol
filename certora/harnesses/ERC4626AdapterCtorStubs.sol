// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// Stubs the ERC4626Adapter and SusdsAdapter valid state confs list so that the dispatch list of each run spec can
// name its constructor's selector-less calls; the scene's models answer each call at its own free callee, and no
// call runs either stub.

// Names the selector of the vault's asset read in the adapter's constructor.
contract ERC4626VenueCtorStub {
    address internal answer;

    function asset() external view returns (address) {
        return _asset();
    }

    function _asset() internal view returns (address) {
        return answer;
    }
}

// Names the selector of the USDC approval in each adapter's constructor.
contract ERC20TokenCtorStub {
    function approve(address spender, uint256 amount) external returns (bool) {
        return _approve(spender, amount);
    }

    // Named parameters, so an internal summary can name them; the body is never the answer.
    function _approve(address spender, uint256 amount) internal returns (bool) {
        return true;
    }
}
