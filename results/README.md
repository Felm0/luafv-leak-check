# Raw results

Measured on 2026-12-29 on one laptop: Windows 11 26H2, build 26300.10251, `luafv.sys` 10.0.26100.9949. No administrator rights.

**Method.** Count the File handles that the System process (PID 4) holds with access mask `0x100001`. Start the program N times. Wait 1.2 s. Count again. `handles` is the difference.

| File | What it holds |
|---|---|
| `15-starts-handles.csv` | Every round: 6 cases, 5 rounds of 15 starts. The order of the cases was reversed on every other round. |
| `15-starts-time.csv` | Time per start for those same runs. Only the median and quartiles were saved, not each start. |
| `150-starts-handles.csv` | Every round, with its UTC time: 3 cases, 3 rounds of 150 starts, using the functions in `LuafvLeak.ps1`. |
| `chart.js` | Draws `chart.svg` from `15-starts-handles.csv`. |

**Noise.** The PC was in use, and other programs can leak during a round. That is the likely reason for the 32 in `gcm-2.6.1-virtualization-off`, round 2, the 41 in `empty-32bit-without-manifest`, round 3, and the 32 in `empty-32bit-with-manifest` with 150 starts, round 3. We kept them. A negative number means that System closed other handles meanwhile.

**Names.** `gcm` is Git Credential Manager, run with `--version`. `runasinvoker` sets `__COMPAT_LAYER=RunAsInvoker`: it does **not** prevent the leak.
