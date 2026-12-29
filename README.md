# LuafvLeak

**Windows 11 can lose kernel memory every time an old 32-bit program starts. This script tells you if your PC does it, which program causes it, and how to avoid it.**

One PowerShell file. No administrator rights, no installation, no registry or driver changes.

*[Leer en español](README.es.md)*

## Check your own PC

Don't take our word for it. Download `LuafvLeak.ps1`, open PowerShell in that folder, and run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\LuafvLeak.ps1 -SelfTest
```

It builds small test programs, starts them, counts what Windows leaves open, and deletes them. `Affected : True` means your PC has the leak. In that case, the test itself leaves about 100 handles until the next reboot.

![Handles left open in System after 15 starts, five rounds per case](results/chart.svg)

Every round is in [`results/`](results/README.md), including the noisy ones.

## The problem

On affected builds, each start of a 32-bit program **without an application manifest** leaves File handles open in the System process (PID 4). They stay there until you reboot, and they hold kernel memory. The leak happens in UAC file virtualization (`luafv.sys`), a compatibility feature that Windows turns on for exactly those programs.

You may be running one without knowing it. **Git Credential Manager 2.6.1**, seen here with Git for Windows 2.49, is one, and Git starts it on HTTPS fetches and pushes.

## What we measured

One laptop, Windows 11 26H2 build 26300.10251, `luafv.sys` 10.0.26100.9949.

An empty 32-bit test program, 3 rounds of 150 starts:

| Same program | Handles left per round |
|---|---|
| Without manifest | 300, 302, 300 |
| With an `asInvoker` manifest | 4, 2, 32 |
| Without manifest, started with `-Run` | 0, 0, 4 |

Git Credential Manager (`--version`), 5 alternating rounds of 15 starts:

| Version | Handles left per round | Median time per start |
|---|---|---|
| 2.6.1, 32-bit | 30, 32, 30, 30, 30 | 344 ms |
| 3.0.2, 64-bit | 0, 0, 0, 0, 4 | 218 ms |

Other programs were running, so small differences are noise. The time difference comes from the new version as a whole, not only from the leak.

On that laptop, System gained about 1,500 handles per hour. The memory cost was modest: roughly 6 KB per start (a noisy estimate). Heavier use can be much worse: [another project](https://github.com/Open-BFME/Open-BFME-1/issues/208) reported 8 GB of paged pool from an old compiler, and found the same trigger before we did. There is also a [Microsoft Q&A thread](https://learn.microsoft.com/en-us/answers/questions/6061272/org-wide-kernel-memory-leak-in-luafv-sys-luaf-tag) about the leak. When we read it in December 2026, it had no confirmed fix.

## Use it

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\LuafvLeak.ps1
```

| Add this | What it does |
|---|---|
| *(nothing)* | Read-only check: handles, kernel memory, driver version |
| `-SelfTest` | Proves whether this PC leaks, using small programs it builds and deletes |
| `-Watch 120` | Lists the programs that trigger it during 120 seconds |
| `-Inspect C:\Tools\old.exe` | Says whether that program would trigger it |
| `-Run C:\Tools\old.exe -Arguments "/x"` | Runs it with virtualization off, for that run only |

`-SelfTest` and `-Run` accept `-WhatIf`, which shows what would happen without doing it. On an affected PC, `-SelfTest` itself leaves about 100 handles until the next reboot.

## Fix it

1. **Update the program.** For Git, install Git for Windows 2.53 or later: it brings a 64-bit Git Credential Manager.
2. **If there is no newer version,** start it with `-Run`.
3. **Reboot once** to get back the memory already lost.

There is nothing to undo: `-Run` only affects the process it starts.

## Limits

- `-Run` does not cover programs started by that program. Running `git` through it does **not** help; update Git instead.
- With virtualization off, an old program that writes to `Program Files` or `Windows` gets "access denied" instead of a silent redirect to `VirtualStore`. Files it saved there before will not be visible to it.
- `-Watch` can miss programs that live only a few milliseconds.
- It reads undocumented Windows structures, so a future build could break it.
- Tested on one PC and one build. Reports from other builds are welcome.
- Requires 64-bit Windows. Tested with Windows PowerShell 5.1, not with PowerShell 7.

## Tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1
```

## License

MIT
