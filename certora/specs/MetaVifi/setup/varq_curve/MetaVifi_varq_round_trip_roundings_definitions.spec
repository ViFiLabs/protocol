// The roundings of a purchase of fiat tokens and their sale at equal rates, as plain arithmetic.

// One redemption token, WAD, and the WAD of one raw USDC unit.
definition MV_TRIP_WAD() returns mathint = 10^18;
definition MV_TRIP_UNIT() returns mathint = 10^12;

// What a trip at equal rates leaves: the rate, the fiat mint and the later rate are floors, and the exit burns no
// more fiat than the purchase minted.
definition MV_TRIP_ROUNDINGS(mathint fiat, mathint redemption, mathint mintedFiat, mathint minted, mathint rate,
    mathint rateAfter, mathint exercised) returns bool =
    redemption > 0 && rate > MV_TRIP_WAD() && minted >= MV_TRIP_UNIT() && minted < 2^56 * MV_TRIP_UNIT()
    && rate * redemption <= fiat * MV_TRIP_WAD()
    && mintedFiat * MV_TRIP_WAD() <= minted * rate && minted * rate < (mintedFiat + 1) * MV_TRIP_WAD()
    && (fiat + mintedFiat) * MV_TRIP_WAD() < (rateAfter + 1) * (redemption + minted)
    && exercised * rateAfter < (mintedFiat + 1) * MV_TRIP_WAD();
