# The Amazing Spider-Man (PS3) — recompilation port

**Work in progress — no release yet.** A static recompilation of the PS3 version (BLUS-30828) with
[ps3recomp](https://github.com/sp00nznet/ps3recomp), built the same way as
[demons-souls-recomp](https://github.com/timboat/demons-souls-recomp), with higher frame rates and resolutions
as the goal.

Where it stands: the Windows build (Direct3D 12; on Linux it runs through Proton) boots through the intro
and menus into the Oscorp tower gameplay and has been played to the QuarantineRoom area. Stalls and
rendering bugs are still being fixed, so there is nothing to download yet. Progress is logged in
[docs/NOTES.md](docs/NOTES.md).

## Bring your own disc

This repository contains **no game files, no keys, no EBOOT, no recompiled game code and no assets**.
You need your own legally dumped disc of *The Amazing Spider-Man* (USA, BLUS-30828). Setup will extract,
decrypt and recompile everything locally from your dump. Never commit or upload anything from your copy.

Status and roadmap: [docs/PLAN.md](docs/PLAN.md).
