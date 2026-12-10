// The depth addition's registration point, its books fixed, for the depth NAV point spec, which imports this file.

// The parked fiat as the registration leaves it on the full genesis legs, and a hub the addition pulls from.
function mvDepthNavPointPinTheBooks() {
    require(ghostMvOneCurrencyZF256 == 49173000000000000000000000,
        "UNSAFE: the parked fiat as a registration on the full genesis legs leaves it");
    require(ghostMvOneCurrencyHU256 == 50000000000,
        "UNSAFE: a hub of 50,000 USDC, the genesis buffer's size, the addition's pull free up to it");
}
