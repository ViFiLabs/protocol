// Runs the NGN point's two admission rules and its reach; each conf runs its own group of them.
import "ViFiFactory_create_currency_ngn_point.spec";

use rule utVfACompletedCreationAtTheNgnPointTookTheOracleGate;
use rule utVfACompletedCreationAtTheNgnPointTookTheSignedAmplification;
use rule rcVfCreateCurrencyCanReturnAtTheNgnPoint;
