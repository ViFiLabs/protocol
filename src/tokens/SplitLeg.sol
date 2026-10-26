// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice One leg of a split: an 18-decimal ERC20 that only the core may mint or burn.
/// @dev 18 decimals regardless of the corridor's fiat convention: the core's maths is
/// WAD-native and converts at the boundary, so the token never carries a scale.
/// @dev IT IS A BASE, AND `FT`/`RT` REMAIN TWO TYPES, WHICH IS THE POINT. The two legs were
/// character-for-character identical below their notice line, so one contract deployed twice
/// would have been shorter still. It would also have deleted a guard no parameter can
/// replicate, because this one is enforced by the COMPILER: `DataTypes.Currency` holds them as
/// `FT ft; RT rt;` and the core pairs the two through thirty-odd `ftIsCurrency0` ternaries,
/// with `ViFiFactory.createCurrency` typing its locals the same way. Under one type every one
/// of those pairings type-checks when TRANSPOSED. The duplication is therefore collapsed
/// UPWARD into a base rather than sideways into a single token.
/// @dev THE GATE IS A `virtual` HOOK AND THE ERROR STAYS ON EACH LEG, which is the one
/// concession this shape makes and it is forced rather than chosen. Solidity does not resolve
/// an inherited error through the derived contract's name -- `FT.NotMetaVifi` against an error
/// declared here is solc **9582**, "member not found ... in type(contract FT)" -- and the name
/// cannot be re-declared on the leg to bring it back (solc **9097**). Since `FT.NotMetaVifi`
/// and `RT.NotMetaVifi` are the names the suite reverts against, the declaration stays where
/// callers can see it and the base reaches it through `_onlyMetaVifi`. Both legs revert the same
/// `NotMetaVifi()` selector they always did.
abstract contract SplitLeg is ERC20 {
    address internal immutable metaVifi;

    constructor(string memory name_, string memory symbol_, address metaVifi_) ERC20(name_, symbol_) {
        metaVifi = metaVifi_;
    }

    /// @dev Implemented by each leg, so that each leg owns the error it names. See the contract
    /// docblock: this is a compiler constraint on error scoping, not a policy difference.
    function _onlyMetaVifi() internal view virtual;

    modifier onlyMetaVifi() {
        _onlyMetaVifi();
        _;
    }

    function mint(address to, uint256 amount) external onlyMetaVifi {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyMetaVifi {
        _burn(from, amount);
    }
}
