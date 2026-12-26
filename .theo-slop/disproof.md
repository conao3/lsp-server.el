# Independent disproof

Reviewed Stage 1 at `e16f2b075d687b58f498054ba312632bbb710b5d` against `4834b76a2a0297f2c19ec298ba5a33ec83da2c5c`. Only audit artifacts differ. Counts include both audit IDs and one candidate each from 10wh.md and ci-wins.md.

**3 survived, 1 disproved, 0 vetoed.** No workflow lock change. No library, test or public API changes.

## A1 survived | Invalid LSP request IDs

The strongest counterargument is that JSON-RPC permits null. [LSP 3.17](https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/#requestMessage) narrows RequestMessage.id to integer or string and defines integer as signed 32-bit. ResponseMessage separately permits null.

On Debian 13 with Emacs 30.1, the two audit payloads sent through `lsp-server-dispatch-message` returned results and moved a fresh server from new through running to shutdown. I repeated both methods with the same ID on a fresh server per row, counting registered handler calls.

| ID | Calls | Final state |
| --- | ---: | --- |
| null, -2147483649, 2147483648 (each) | 2 | shutdown |
| -2147483648, 2147483647, "x" (each) | 2 | shutdown |
| false | 0 | new |

`lsp-server-run` passes bodies directly to dispatch. The predicate at lsp-server-dispatch.el:125-143 admits the first row before serialization and state updates. Follow the false control (-32600 with null response ID) before invoking handlers. Keep missing IDs as notifications and preserve the second row. The nulls in test/lsp-server-tests.el:181-206 and test/stdio.el concern errors, data, results or params. Restricting request IDs could affect permissive clients sending non-LSP values. No in-tree consumer requires them.

## A2 survived | First-fragment assertion can miss an early reply

All four ERT stdio tests passed. In an isolated pipeline run, advice on `process-send-string` and `accept-process-output` recorded (bytes sent, cumulative waits) of (7, 0) then (66, 0). At test/stdio.el:70-79 the empty expectation skips the loop. Output already delivered could fail the assertion, but a correct reply produced too early and delivered after send two would pass both comparisons.

This is a test gap only. The actual header loop requests one byte at a time (lsp-server-io.el:42-55). In the controlled reader, intercept the read after seven bytes and verify it requests byte eight before returning any frame, then supply the remainder and check the body. Keep the existing three-byte fixture, pipeline ordering, large payload and exit assertions.

**Victim-Sleep Veto Rule.** Keep the 0.1 s output waits and 15 s timeout. They service or bound a live child. No victim sleep was proposed for removal. Adding a delay cannot prove the child consumed the prefix.

## UTF32 survived | Repeated long-line lookup only

README.org documents optional UTF-32 and test/lsp-server-tests.el:56-92 exercises negotiated encodings. The width helper always returns one for UTF-32. Keep the public signature, validation, widening, field handling, line lookup, point restoration and UTF-8/16 split checks. Clamp the offset to the remaining character count before adding it to point.

I byte-compiled both functions and the width helper in memory. The 10wh.md trial agreed on 48 combinations of lines 0, 1, 2, 3, 4, 99 and offsets 0 through 5, 99 and one above most-positive-fixnum in a narrowed mixed-width buffer with a field, empty line and trailing newline. Both returned point 262144 for offset 262143 on the audit line.

To challenge fixed ordering and short timings, I alternated which implementation ran first across ten pairs, collecting garbage before each batch. Each row gives microseconds per call for 8 baseline and 8000 trial calls.

| Baseline | Trial |
| ---: | ---: |
| 13137.974 | 0.6603 |
| 12296.793 | 0.562 |
| 11732.638 | 0.8192 |
| 11045.264 | 0.5776 |
| 11567.371 | 0.5559 |
| 11680.287 | 0.5686 |
| 12007.396 | 0.6187 |
| 11965.272 | 0.5429 |
| 14110.121 | 0.5495 |
| 11608.85 | 0.5658 |

Even the fastest baseline divided by the slowest trial exceeds 13000x. This clears 1.5x for this warm query only. It says nothing about typical line lengths or session throughput.

## CI1 disproved | Parallel build below threshold

The Makefile permits three leaf compilations before lsp-server.elc. The workflow runs make check once after Cask installation. Recomputing the median of the ten paired differences in ci-wins.md gives 87.6130685 ms per forced build. Even summing six jobs gives only 0.526 runner seconds, with no demonstrated wall-time saving of one second. Leave the workflow and actions.lock unchanged.

## Coverage

Checked the API snapshot against the library entry points, echo server, README and tests. Retain all exports, including generated struct operations. No dead code or whole-test deletion established. Serialization before lifecycle changes protects against invalid handler output. The seven make check runs in baseline.json are Stage 1 evidence. Stage 2 ran targeted dispatch and position probes and the four ERT tests, without rerunning Cort or the CI matrix.
