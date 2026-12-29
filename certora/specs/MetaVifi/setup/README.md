The setup of the core's scenes: a base, and one folder of models, starting points and helpers per topic.

Folders:
- `core/`: the core's storage, its neighbours' models, the layers its scenes choose from, and shared helpers.
- `currency/`: two currencies, a currency's registration, and the starting points of expansions and round trips.
- `depth/`: the depth, capacity and raise scenes: their harnesses, starting points and helpers.
- `libmodels/`: models of the core's own libraries, which a scene imports in place of the library's code.
- `math/`: the math scenes: their harnesses, and the facts and bounds their rules take.
- `otc/`: the desk's scene and the starting points of its fills and round trips.
- `termination/`: the termination and theta clock scenes: their harnesses, cuts and starting points.
- `varq_curve/`: the scene of a round trip on the pool's curve.
- `venues/`: the venue scenes: their stand-ins, starting points and helpers.
- `waterfall/`: the scenes of the mark and of the loss waterfall: their harnesses, starting points and helpers.

Files:
- `MetaVifi_base.spec`: the core's base: its contract alias, constants, bounds and the start every scene's setup takes.
- `MetaVifi_definitions.spec`: the valid state spec's methods entries, definitions and helpers.
