// Entry file for the registration revert rules; adds no rule, joins their setups. Own file: each run verifies one entry file.

import "MetaVifi_reverts_genesis.spec";
import "../MetaVifi_genesis/MetaVifi_currency_genesis_valid_state.spec";
import "../setup/currency/MetaVifi_currency_genesis_grounded.spec";
import "../setup/core/MetaVifi_cw3_multi.spec";
import "../setup/currency/MetaVifi_currency_genesis_cuts.spec";

use rule rvMvRegisterCurrencyRefusesACallerOtherThanTheFactory;
use rule rvMvRegisterCurrencyRefusesWhileTheProtocolIsPaused;
use rule rvMvRegisterCurrencyRefusesARegisteredId;
use rule rvMvRegisterCurrencyRefusesAThetaFloorBelowTheCoreBound;
