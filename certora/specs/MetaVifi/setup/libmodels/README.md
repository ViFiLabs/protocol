Models of the core's own libraries, which a scene imports in place of the library's code.

A model answered at its call sites writes nothing, returns free values and reads none of the core's rows.

Files:
- `AirlockLib_model_multi.spec`: AirlockLib over two currencies' rows: free views but liquidCapacity, mutators writing
  nothing.
- `AirlockLib_model_multi_partial.spec`: AirlockLib's pool functions over two currencies' rows.
- `AirlockLib_model_partial.spec`: AirlockLib's pool functions: views free but zero capacity once terminated, mutators
  write-free; hub functions real.
- `AycLib_model.spec`: AycLib answered at its call sites, its views free.
- `MetaVifi_hub_push_refusal_reads_free.spec`: what a hub push reads only to refuse, answered free per call: the
  unbooked loss, the NAV and the desk's check.
- `OtcLib_model.spec`: OtcLib answered at its call sites.
- `TerminationLib_model.spec`: TerminationLib answered at its call sites, its one view free.
- `VARQLib_model.spec`: VARQLib answered at its call sites.
- `WaterfallLib_model.spec`: WaterfallLib over the scalar mirrors.
- `WaterfallLib_model_bounded_mark.spec`: WaterfallLib over the scalar mirrors, the mark's float bounded.
- `WaterfallLib_model_multi.spec`: WaterfallLib over two currencies' rows.
- `WaterfallLib_model_multi_bounded_mark.spec`: WaterfallLib over two currencies' rows, the mark's float bounded.
- `WaterfallLib_navwad_free.spec`: WaterfallLib's NAV answered free per call, for the depth functions' NAV check;
  nothing else of WaterfallLib is cut.
