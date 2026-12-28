// The holders' book as the call's first reservation or fee booking sees it, for the rule on an epoch's price.

// Whether a reservation or a fee booking ran yet.
ghost bool ghostVuSkReserved;

// The core's NAV, WAD.
ghost mathint ghostVuSkNavAtReserve;

// The vault's senior claims, the unpaid obligations and the queued fees, WAD.
ghost mathint ghostVuSkSeniorAtReserve;

// The share supply.
ghost mathint ghostVuSkSupplyAtReserve;
