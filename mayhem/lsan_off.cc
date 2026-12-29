// Build-time LeakSanitizer off-switch (fleet policy); ASan stays active.
extern "C" int __lsan_is_turned_off() { return 1; }
