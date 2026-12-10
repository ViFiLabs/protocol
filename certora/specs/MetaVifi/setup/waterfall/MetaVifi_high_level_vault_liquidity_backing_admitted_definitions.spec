// A venue's price age as AycLib's writers leave it, which the liquidity backing admitted run file imports.

// AycLib's AYC_MAX_AGE_MIN and AYC_MAX_AGE_MAX, one day and thirty days in seconds.
definition MV_LISTED_MAX_AGE_MIN_CVL() returns mathint = 86400;
definition MV_LISTED_MAX_AGE_MAX_CVL() returns mathint = 2592000;

// listAdapter writes a venue's params whole at its listing, refusing any other price age; delistAdapter deletes them.
function requireMvPriceAgeAsWritten(address v) {
    require(ghostMvAycListed[v] => ghostMvAycParamsMaxAge256[v] >= MV_LISTED_MAX_AGE_MIN_CVL()
            && ghostMvAycParamsMaxAge256[v] <= MV_LISTED_MAX_AGE_MAX_CVL(),
        "SAFE: listAdapter admits a price age of 1 to 30 days, and no setter writes it");
    require(!ghostMvAycListed[v] => ghostMvAycParamsMaxAge256[v] == 0,
        "SAFE: a venue never listed has no params, and delistAdapter deletes a delisted venue's");
}
