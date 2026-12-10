// OracleZk on its own: the gate it publishes to is the OracleGate model.

import "OracleZk_base.spec";
import "../../OracleGate/setup/OracleGate_cvl.spec";

// No neighbour pin: the model's poke returns a free verdict and keeps no state this scene reads, so the floor's
// setupOracleZk is the whole setup.
