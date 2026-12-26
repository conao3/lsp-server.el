# Stage 1 audit

Base `4834b76a2a0297f2c19ec298ba5a33ec83da2c5c`. Seven warm checks passed all 19 cases each. See baseline.json for the environment and audit.json for reproduction steps.

## A1. Invalid request IDs can change lifecycle state

In lsp-server-dispatch.el the valid-id check accepts null and unbounded integers. On Emacs 30.1 I sent initialize with a null ID and shutdown with ID 2147483648 via lsp-server-dispatch-message. Both succeeded. The server reached shutdown without a single valid LSP request ID. The [LSP 3.17 request definition](https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/#requestMessage) restricts IDs to strings and signed 32-bit integers. JSON-RPC alone permits null, so verify against the LSP contract.

## A2. The first fragment has no independent silence check

In test/stdio.el the pipeline helper compares an empty buffer with an empty expectation without servicing the child pipe. The two sends can coalesce. The complete response and exit assertions remain useful. Keep the test and use a controlled reader to verify partial input if that guarantee is intended.

## Purge review

Reviewed the four library files, echo server, Cort cases, ERT sessions and checkdoc driver. No whole test qualifies for removal. The UTF-16 cases overlap but cover distinct narrowing, field and offset behavior. The 0.1 second process waits return on output and the 15 second timeout bounds a live session. No unnecessary sleeps or victim sleeps flagged. No confirmed dead code. Dispatch serialization validates queued output before state changes, so framing it later is insufficient evidence to remove validation.
