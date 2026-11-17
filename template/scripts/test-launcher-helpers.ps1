# Checks the launcher helpers in scripts/install-utils.ps1 under the PowerShell that run.bat starts
# (Windows PowerShell 5.1). Run it with:  powershell -NoProfile -File scripts\test-launcher-helpers.ps1
# The launchers were once only parsed, never executed, under 5.1, and a plain "Using CPython ..." line on
# stderr aborted every first run.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "install-utils.ps1")

function Assert-That([bool]$Condition, [string]$Message) {
  if (-not $Condition) { throw "FAILED: $Message" }
  Write-Host "ok: $Message"
}

# 1. stderr output from a native command is captured, not fatal, and the exit code survives.
$result = Invoke-InstallNative "cmd.exe" @("/c", "echo progress on stderr 1>&2 & exit 3")
Assert-That ($result.ExitCode -eq 3) "native exit code is returned (got $($result.ExitCode))"
Assert-That (($result.Output -join " ") -match "progress on stderr") "stderr text is captured as a plain line"
Assert-That ($ErrorActionPreference -eq "Stop") "the caller's ErrorActionPreference is restored"

$clean = Invoke-InstallNative "cmd.exe" @("/c", "echo fine & exit 0")
Assert-That ($clean.ExitCode -eq 0) "a successful command returns exit code 0"

# 2. A quiet probe drops stderr without failing and leaves the exit code in $LASTEXITCODE.
$quiet = Invoke-NativeQuiet "cmd.exe" @("/c", "echo engine not running 1>&2 & exit 1")
Assert-That ($LASTEXITCODE -eq 1) "a quiet probe keeps the exit code (got $LASTEXITCODE)"
Assert-That ($quiet.Count -eq 0) "a quiet probe drops stderr"
$listed = Invoke-NativeQuiet "cmd.exe" @("/c", "echo id-123 & exit 0")
Assert-That (($listed -join " ") -match "id-123") "a quiet probe returns stdout"
Assert-That ($ErrorActionPreference -eq "Stop") "the caller's ErrorActionPreference is restored after a probe"

# 3. An interrupted setup's .venv (no Python inside) is removed; a working one is never touched.
$scratchParent = if ($env:LAUNCHER_TEST_SCRATCH_ROOT) { $env:LAUNCHER_TEST_SCRATCH_ROOT } else { Join-Path $env:LOCALAPPDATA "launcher-kit-test-scratch" }
$scratchParent = [IO.Path]::GetFullPath($scratchParent).TrimEnd([IO.Path]::DirectorySeparatorChar)
$userTemp = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA "Temp")).TrimEnd([IO.Path]::DirectorySeparatorChar)
if ($scratchParent -eq $userTemp -or $scratchParent.StartsWith($userTemp + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
  throw "Launcher test scratch must be outside the Windows user Temp directory."
}
New-Item -ItemType Directory -Path $scratchParent -Force | Out-Null
Assert-InstallDirectoryHasNoLinks $scratchParent
$scratchParent = (Resolve-Path -LiteralPath $scratchParent).ProviderPath.TrimEnd([IO.Path]::DirectorySeparatorChar)
$scratch = Join-Path $scratchParent ("launcher-helper-test-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $scratch | Out-Null
$links = @()
try {
  Initialize-Install -RepositoryRoot $scratch -ProductName "helper test"

  # A log failure after the file is opened must release the handle and report
  # the actual storage error instead of retrying against our own lock.
  $originalLogFunction = ${function:Add-InstallLog}
  $lockFailure = $null
  $lockStillHeld = $false
  $probe = $null
  try {
    function Add-InstallLog { throw (New-Object IO.IOException('synthetic log failure')) }
    try { Enter-InstallLock -TimeoutSeconds 1 } catch { $lockFailure = $_.Exception.Message }
    $lockStillHeld = $null -ne $script:InstallLock
    try {
      $probe = [IO.File]::Open((Join-Path $script:InstallState 'install.lock'),
        [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    } catch [IO.IOException] { $lockStillHeld = $true }
  } finally {
    if ($probe) { $probe.Dispose() }
    if ($script:InstallLock) { $script:InstallLock.Dispose(); $script:InstallLock = $null }
    Set-Item -Path function:Add-InstallLog -Value $originalLogFunction
  }
  Assert-That (-not $lockStillHeld) "failed lock setup releases its file handle"
  Assert-That ($lockFailure -eq 'synthetic log failure') "lock setup reports the original log failure"

  $competingHandle = [IO.File]::Open((Join-Path $script:InstallState 'install.lock'),
    [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
  $contended = $false
  try { Enter-InstallLock -TimeoutSeconds 1 } catch { $contended = $_.Exception.Message -match 'Another .* installation' }
  finally { $competingHandle.Dispose() }
  Assert-That $contended "a genuinely held lock still reports contention"
  Enter-InstallLock -TimeoutSeconds 2
  Assert-That ($null -ne $script:InstallLock) "the lock can be acquired after contention clears"
  Exit-InstallLock
  Assert-That ($null -eq $script:InstallLock) "a successful lock can be released"

  New-Item -ItemType Directory -Path (Join-Path $scratch ".venv\Lib") -Force | Out-Null
  Remove-IncompleteVenv $scratch
  Assert-That (-not (Test-Path -LiteralPath (Join-Path $scratch ".venv"))) "a .venv without Python is removed"

  New-Item -ItemType Directory -Path (Join-Path $scratch ".venv\Scripts") -Force | Out-Null
  Set-Content -LiteralPath (Join-Path $scratch ".venv\Scripts\python.exe") -Value "stub"
  Remove-IncompleteVenv $scratch
  Assert-That (Test-Path -LiteralPath (Join-Path $scratch ".venv\Scripts\python.exe")) "a .venv with Python is left alone"

  Remove-IncompleteVenv (Join-Path $scratch "does-not-exist")
  Assert-That $true "a missing folder is a no-op"

  Remove-Item -LiteralPath (Join-Path $scratch ".venv\Scripts\python.exe") -Force
  Remove-IncompleteVenv $scratch
  $outside = Join-Path $scratch "outside"
  New-Item -ItemType Directory -Path $outside | Out-Null
  Set-Content -LiteralPath (Join-Path $outside "keep.txt") -Value "keep"
  $link = Join-Path $scratch ".venv"
  New-Item -ItemType Junction -Path $link -Target $outside | Out-Null
  $links += $link
  $refused = $false
  try { Remove-IncompleteVenv $scratch } catch { $refused = $_.Exception.Message -match 'link or junction' }
  Assert-That $refused "a junction as .venv is refused"
  Assert-That (Test-Path -LiteralPath (Join-Path $outside "keep.txt")) "junction target contents survive"
  [IO.Directory]::Delete($link)
  $links = @()

  New-Item -ItemType Directory -Path $link | Out-Null
  $nestedLink = Join-Path $link "nested"
  New-Item -ItemType Junction -Path $nestedLink -Target $outside | Out-Null
  $links += $nestedLink
  $refused = $false
  try { Remove-IncompleteVenv $scratch } catch { $refused = $_.Exception.Message -match 'link or junction' }
  Assert-That $refused "a nested junction is refused"
  Assert-That (Test-Path -LiteralPath (Join-Path $outside "keep.txt")) "nested junction target contents survive"
  [IO.Directory]::Delete($nestedLink)
  $links = @()

  New-Item -ItemType Directory -Path (Join-Path $outside ".venv") | Out-Null
  $rootLink = Join-Path $scratch "linked-repository"
  New-Item -ItemType Junction -Path $rootLink -Target $outside | Out-Null
  $links += $rootLink
  $refused = $false
  try { Remove-IncompleteVenv $rootLink } catch { $refused = $_.Exception.Message -match 'link or junction' }
  Assert-That $refused "a linked repository root is refused"
  Assert-That (Test-Path -LiteralPath (Join-Path $outside ".venv")) "environment through a linked root survives"
  $refused = $false
  try { Remove-IncompleteVenv ([IO.Path]::GetPathRoot($scratch)) } catch { $refused = $_.Exception.Message -match 'filesystem root' }
  Assert-That $refused "filesystem root is refused"
} finally {
  foreach ($linkPath in $links) {
    if (Test-Path -LiteralPath $linkPath) {
      $item = Get-Item -LiteralPath $linkPath -Force
      if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) { throw "Unexpected test link replacement: $linkPath" }
      [IO.Directory]::Delete($linkPath)
    }
  }
  $resolvedScratch = (Resolve-Path -LiteralPath $scratch -ErrorAction Stop).ProviderPath
  if (-not [string]::Equals($resolvedScratch, $scratch, [StringComparison]::OrdinalIgnoreCase) -or
      -not $resolvedScratch.StartsWith($scratchParent + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to clean unexpected test path: $resolvedScratch"
  }
  Assert-InstallDirectoryHasNoLinks $resolvedScratch
  Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
}
Write-Host "All launcher helper checks passed."
