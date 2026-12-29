The setup of the gate's scene: its base, its premises and its starting points.

Files:
- `OracleGate_base.spec`: the gate's base: its contract alias, constants and bounds, with no neighbour model.
- `OracleGate_cvl.spec`: OracleGate for the scenes that do not compile it.
- `OracleGate_definitions.spec`: the OracleGate valid state spec's helpers.
- `OracleGate_fixed_clocks_definitions.spec`: the gate's activation delay, read through its getter for the clocks'
  invariants, never retyped.
- `OracleGate_fixed_row_definitions.spec`: the valid state of a currency's row in the gate, which the gate's later rules
  require.
- `OracleGate_fixed_row_twins_definitions.spec`: the reads of a currency's row, each computed as the gate computes it.
- `OracleGate_live_price_empty_store_definitions.spec`: NGN from before its registration: the gate's row and OracleZk's
  store empty, one price stored after the first bind.
- `OracleGate_live_price_points_definitions.spec`: NGN from its registration on the client's settings, and the one price
  each point rule sends through the gate.
- `OracleGate_live_price_request_definitions.spec`: the live price points with NGN's proof request bound at the
  registration, and every party a plain address.
- `OracleGate_pending_row.spec`: waiting print: signed by its deadline, charged in its window, dated no later; none
  waiting, no charge.
- `OracleGate_properties_definitions.spec`: the OracleGate properties spec's helpers.
- `OracleGate_rebind_same_print_point_definitions.spec`: NGN from its registration at 00:00.
- `OracleGate_solo.spec`: OracleGate on its own: the OracleZk it reads and binds and the governance its functions ask
  are models.
- `OracleGate_storage.spec`: OracleGate's storage mirrors, imported only through the scene's floor, which declares the
  alias _OracleGate.
