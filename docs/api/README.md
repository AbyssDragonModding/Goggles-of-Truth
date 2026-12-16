# C3 API notes, one file per translated module

Each module thread writes `docs/api/<module>.md` here: the Zig-to-C3 name mapping (functions, types, faults), where the
C3 version differs from Zig, and gotchas later threads need. Read the files of the modules you import before
translating. (threads, host, version: see the module's own doc comments.)
