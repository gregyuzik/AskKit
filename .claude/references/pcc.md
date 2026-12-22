# Private Cloud Compute in development

Three things keep a development run off Private Cloud Compute: the context gate, the entitlement and
the development park. ARCHITECTURE.md §3 says how each works ("Entitlements", "The development park",
"Private Cloud Compute's context gate"), and docs/ADOPTING.md's "Private Cloud Compute"
how a host opts a run in.

To measure the tier, use a signed build of an app that holds the entitlement and declares it, launched
with the opt-in (`ASK_LIVE_PCC=1`), or a TestFlight build, which is never parked. The demo can't: it
declares no entitlement, so its settings card says Private Cloud Compute isn't enabled in this build.
A diagnostics row in the host's settings runs `AskEval` on the tier that serves (ARCHITECTURE.md,
"Evaluation and diagnostics").
