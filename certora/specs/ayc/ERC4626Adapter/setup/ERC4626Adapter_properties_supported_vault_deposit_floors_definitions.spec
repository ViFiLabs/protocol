// The vault's two floors as free functions, for the light runs of a supported vault's deposit and of a venue's pull.

// The floors' answers, free: the exact floors are one choice of them, so a Verified here covers the exact ones.
persistent ghost ghostEaMintedSharesFloor(mathint, mathint, mathint) returns mathint;
persistent ghost ghostEaSharesValueFloor(mathint, mathint, mathint) returns mathint;

// The shares a deposit of usdcIn mints over `supply` shares and `assets` total assets.
function eaMintedShares(mathint usdcIn, mathint supply, mathint assets) returns mathint {
    if (supply == 0) {
        return usdcIn;
    }
    mathint minted = ghostEaMintedSharesFloor(usdcIn, supply, assets);
    require(minted >= 0, "SAFE: a floor of numbers that are not negative");
    return minted;
}

// What `shares` are worth over `supply` shares and `assets` total assets.
function eaSharesValue(mathint shares, mathint supply, mathint assets) returns mathint {
    if (supply == 0 || shares == 0) {
        return 0;
    }
    mathint value = ghostEaSharesValueFloor(shares, supply, assets);
    require(value >= 0, "SAFE: a floor of numbers that are not negative");
    return value;
}
