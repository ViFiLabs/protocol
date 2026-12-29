// Entry file for the refusal to deploy into an untrusted venue, each read answered by the venue. Own file: its answers.

import "MetaVifi_reverts_hub_and_binders.spec";
import "../setup/venues/MetaVifi_venues_write_down_trusted_read_raise_stand_in_definitions.spec";

// NOTE: The rule as written; only the deployment's reads of a venue's value and price time change, each now the
// stand-in's own answer or refusal.
use rule rvMvDeployIdleRefusesAnUntrustedRead;
