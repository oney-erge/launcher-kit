# launcher-kit

The launcher helpers shared by oney-erge projects, kept in one place with
[Copier](https://copier.readthedocs.io) so a fix reaches every project.

| File | Purpose |
|---|---|
| `scripts/install-utils.ps1` | Install log and lock, retries, disk-space check, PyTorch build selection, and `Invoke-InstallNative`, which runs native tools without Windows PowerShell 5.1 turning their stderr output into a fatal error |
| `scripts/install-utils.sh` | The same helpers for `run.sh` and `run.command` |
| `scripts/test-launcher-helpers.ps1` | Checks the PowerShell helpers under the Windows PowerShell 5.1 that `run.bat` starts |

Each project keeps its own `run.bat`, `run.ps1`, `run.sh` and `run.command`,
which dot-source these helpers.

Interrupted Windows environment repair refuses to recursively delete an
environment reached through, or containing, a link or junction. Move the
repository to an ordinary directory or resolve the incomplete environment
manually if that diagnostic appears. The PowerShell helper checks use a small
scratch directory outside the Windows user Temp folder; set
`LAUNCHER_TEST_SCRATCH_ROOT` to choose its parent.

## PyTorch builds

A project that runs PyTorch declares one uv dependency group per CUDA build,
each taking `torch` from the matching PyTorch index, so every version is in
`uv.lock` and an unavailable combination cannot be locked. `Get-CudaGroup`
(PowerShell) and `install_cuda_group` (shell) return the newest of those groups
the NVIDIA driver supports. The launcher passes it to `uv sync --group`. No
CUDA or PyTorch version belongs in a launcher.

## Use

Add the helpers to a project (from its root):

```bash
uvx copier copy --defaults gh:oney-erge/launcher-kit .
```

Pull in a newer version later:

```bash
uvx copier update --defaults -a .copier-answers.launcher-kit.yml
```

Copier records the template version in `.copier-answers.launcher-kit.yml`.
Release a change here by committing it and pushing a new `vX.Y.Z` tag.
