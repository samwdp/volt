# Builds the Odin tree on Windows. Usage: ./build.ps1 [build|run|run-hidden|test|play]
param(
    [ValidateSet('build', 'run', 'run-hidden', 'test', 'play')]
    [string]$Task = 'build'
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$Odin = if ($env:ODIN) { $env:ODIN } else { 'C:\tools\odin\odin.exe' }
$OdinRoot = Split-Path $Odin -Parent
$Out = Join-Path $Root 'build'
$Flags = @("-collection:libs=$Root\libs", '-vet', '-strict-style')

New-Item -ItemType Directory -Force $Out | Out-Null
Copy-Item (Join-Path $OdinRoot 'vendor\sdl3\SDL3.dll') $Out -Force

function Invoke-Odin {
    & $Odin @args
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

function Build-All {
    Invoke-Odin build "$Root\volt" "-out:$Out\volt.exe" @Flags
    Invoke-Odin build "$Root\user" '-build-mode:dll' "-out:$Out\user.dll" @Flags
}

switch ($Task) {
    'build' { Build-All }
    'run' { Build-All; & "$Out\volt.exe"; exit $LASTEXITCODE }
    'run-hidden' { Build-All; & "$Out\volt.exe" --shell-hidden; exit $LASTEXITCODE }
    'test' { Invoke-Odin test "$Root\libs\buffer" "-out:$Out\buffer_test.exe" @Flags }
    # SDL video state is process-global, so Plays run on one thread.
    'play' { Invoke-Odin test "$Root\plays" "-out:$Out\plays.exe" '-define:ODIN_TEST_THREADS=1' @Flags }
}
