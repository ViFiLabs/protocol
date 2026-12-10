# The theta clock's records

These runs state how a theta clock's paused time fits its time below the floor, and that its breach time stays
within the record's age. They are part of the core's valid state, run on their own.

- `MetaVifi_valid_state_theta_clock_stretch_run.spec`: a theta clock's paused time fits inside its open stretch below the floor, and is zero above it.
- `MetaVifi_valid_state_theta_vault_views_run.spec`: the paused time within the time below and the breach time within the record's age, the vault's views free, the setters out.
