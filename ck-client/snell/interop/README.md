# Snell reference-interoperability tests

Runs CK Client's Snell client against **mihomo's** Snell client/server (the open-source reference
that interoperates with Surge's `snell-server`) over `net.Pipe`, for v1, v2, v3 (the control),
v4 and v5 (v5 uses the v4 record layer, as mihomo does).

```
cd ck-client/snell/interop && go test -count=1 -v ./...
```

Separate module: mihomo is GPL-3.0 and heavy, so it is not a dependency of the CK Client module.
These tests prove wire compatibility with the reference, **not** with Surge's closed-source server,
which was never run here.
