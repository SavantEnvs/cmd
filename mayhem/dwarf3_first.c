// Linked FIRST into the Go fuzz binary. The Go toolchain emits DWARF 4+ for its own units and
// cannot be lowered, but Mayhem triage (and the gate) read the first compilation unit, so this
// -gdwarf-3 unit goes first. The pinned go-fuzz-build archive already exports LLVMFuzzerInitialize
// (cgo wrapper that waits for the Go runtime), so this file must NOT define it.
int mayhem_dwarf3_anchor(void) { return 0; }
