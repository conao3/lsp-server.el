# CI execution time

One measured opportunity in .github/workflows/test.yml. Run `make -j3 build && make check` in the test step. Three leaf modules can compile independently before lsp-server.el. The second make reuses current bytecode. Keep the test recipes sequential.

Median paired saving **0.087613 s per job**, or about **0.526 runner seconds** across six versions if this VM's timing transfers. This is a local estimate excluding queue time. Parallel jobs need not reduce workflow latency by the sum. Ten alternating forced builds on the baseline VM, all successful, timed with Python perf_counter_ns. Columns are `make -B -j1 build` and `make -B -j3 build` in milliseconds.

```
288.49102 161.622875
307.138199 203.58582
221.677644 126.429784
205.307308 130.03917
207.186271 116.556257
200.321915 115.725792
203.65895 121.149956
207.732631 115.47409
196.846628 139.204301
205.84581 140.661068
```

No --max-jobs 1 setting or repeated compilation found. Cask install precedes make check and normally supplies .cask. No explicit dependency cache, concurrency cancellation or job timeout. Cache transfer cost, overlapping runs and hangs were unmeasured, so none receives savings credit. No action reference changes needed.
