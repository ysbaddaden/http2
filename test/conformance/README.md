# h2spec port

Run with `crystal run test/conformance/*_test.cr`.

Cases retain upstream suite, section, and case numbers in their method names.
Expectations still follow the cloned h2spec, including its acceptance of EOF
for most connection and stream errors. An observed wrong error code fails
immediately, even if the connection subsequently closes; this is deliberately
stricter than Go h2spec. RFC 9113 modernization follows the port.
See LICENSE.h2spec for attribution.

Completed upstream groups:

- HPACK: all eight cases.
- HTTP/2: 4.1, 4.2, 5.1.1, 6.1, 6.2, 6.3, 6.4, 6.5 (including subgroups),
  5.4.1 (including its strict case), 6.7, 6.8, 6.9.1, 6.10, 7, 8.1, and 8.2.
- HTTP/2 6.9 and 6.9.2: all cases; 6.9.2/3 duplicates 6.5.2/2.
- HTTP/2 4.3/1 is implemented; /2 and /3 duplicate 6.2/1 and /2.
- HTTP/2 5.5/2 is implemented; /1 duplicates 4.1/1.

Remaining work:

- HTTP/2 invalid connection preface (http2/3.5/2).
- See [COVERAGE.md](COVERAGE.md) for all 147 upstream case mappings.
- Complete case inventory and parity comparison, TLS, CI replacement, and removal
  of the Go tool's server workarounds.
- Update HTTP/2 expectations to RFC 9113 in a separate post-step.

Generic coverage added:

- All generic/2 stream-state acceptance cases.
- generic/3.1, 3.2, 3.9, and 3.10: all cases.
- generic/4/2 (HEAD) and /4 (POST with trailers); /1 and /3 duplicate
  generic/3.2/1 and generic/3.1/1.
- generic/1/1 duplicates http2/3.5/1; generic/3.7/1 duplicates http2/6.7/1.
- generic/3.3, 3.4, 3.5, 3.8, and 5: all cases.
- HTTP/2 concurrency is ported; it skips when no limit is advertised.

Known defects exposed by the port:

- `http2/5.1.1/2`: opening stream 3 after stream 5 returns STREAM_CLOSED instead
  of PROTOCOL_ERROR. The registry treats skipped IDs as closed without retaining
  whether they were ever opened. The upstream assertion is pending until error classification is revisited.
- Response-finalization errors after resets or disconnects are now handled at
  the request-fiber boundary, with dedicated cleanup regression tests.
