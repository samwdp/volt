# Builds the Odin tree on Windows. Usage: ./build.ps1 [build|run|run-hidden|test|play] [out-dir]
# Example: ./build.ps1 build c:/tools/volt/release
param(
    [ValidateSet('build', 'run', 'run-hidden', 'test', 'play')]
    [string]$Task = 'build',
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$Odin = if ($env:ODIN) { $env:ODIN } else { 'C:\tools\odin\odin.exe' }
$OdinRoot = Split-Path $Odin -Parent
$Out = if ($OutDir) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir) } else { Join-Path $Root 'build' }
$Flags = @(
    "-collection:clients=$Root\clients",
    "-collection:libs=$Root\libs",
    "-collection:user=$Root\user",
    '-vet',
    '-strict-style'
)

New-Item -ItemType Directory -Force $Out | Out-Null
Copy-Item (Join-Path $OdinRoot 'vendor\sdl3\SDL3.dll') $Out -Force
Copy-Item (Join-Path $OdinRoot 'vendor\sdl3\ttf\SDL3_ttf.dll') $Out -Force
Copy-Item (Join-Path $OdinRoot 'vendor\sdl3\image\SDL3_image.dll') $Out -Force

function Invoke-Odin {
    & $Odin @args
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

# User Libraries are loaded from the directory of the running executable.
function Build-User-Libraries {
    Invoke-Odin build "$Root\user" '-build-mode:dll' "-out:$Out\user.dll" @Flags
    Invoke-Odin build "$Root\fixtures\user_wrong_abi" '-build-mode:dll' "-out:$Out\user_wrong_abi.dll" @Flags
}

# The tree-sitter C runtime is vendored (vendor\tree-sitter) and built to a DLL the host loads at run time.
function Build-Tree-Sitter {
    $Dll = Join-Path $Out 'tree-sitter.dll'
    $Sources = Get-ChildItem (Join-Path $Root 'vendor\tree-sitter') -Recurse -Include *.c, *.h
    if ((Test-Path $Dll) -and ((Get-Item $Dll).LastWriteTime -ge ($Sources | Measure-Object LastWriteTime -Maximum).Maximum)) { return }
    $Cc = if ($env:CC) { $env:CC } else { 'gcc' }
    $Ts = Join-Path $Root 'vendor\tree-sitter'
    & $Cc -O2 -shared -std=c11 "-I$Ts\include" "-I$Ts\src" "$Ts\src\lib.c" -o $Dll
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

# Config, themes, assets, and the editable User Source Tree must sit next to the exe so a
# release install can rebuild plugins (`user/build.ps1` → `user.dll`) and hot-reload them.
function Copy-Runtime-Tree {
    foreach ($name in @('config', 'themes', 'assets', 'grammars', 'snippets', 'user')) {
        $src = Join-Path $Root $name
        if (Test-Path $src) {
            $dst = Join-Path $Out $name
            if (Test-Path $dst) { Remove-Item -Recurse -Force $dst }
            Copy-Item -Recurse $src $dst
        }
    }
}

# Windows GUI packaging: no console window, embed assets/logo.ico as the exe icon.
function Build-Volt-Exe {
    $Ico = Join-Path $Root 'assets\logo.ico'
    if (-not (Test-Path $Ico)) {
        Write-Error "missing Windows icon: $Ico"
    }
    # Absolute forward-slash path so windres resolves the ICO regardless of cwd.
    $IcoPosix = ($Ico -replace '\\', '/')
    $Rc = Join-Path $Out 'volt-icon.rc'
    Set-Content -Path $Rc -Value "32512 ICON `"$IcoPosix`"" -Encoding ascii
    Invoke-Odin build "$Root\volt" "-out:$Out\volt.exe" @Flags `
        '-subsystem:windows' `
        "-resource:$Rc"
}

function Build-All {
    Build-Tree-Sitter
    Build-Volt-Exe
    Build-User-Libraries
    Copy-Runtime-Tree
}

switch ($Task) {
    'build' { Build-All }
    'run' { Build-All; & "$Out\volt.exe"; exit $LASTEXITCODE }
    'run-hidden' { Build-All; & "$Out\volt.exe" --shell-hidden; exit $LASTEXITCODE }
    'test' {
        Invoke-Odin test "$Root\libs\buffer" "-out:$Out\buffer_test.exe" @Flags
        Invoke-Odin test "$Root\libs\host" "-out:$Out\host_test.exe" @Flags
        Invoke-Odin test "$Root\user\calculator" "-out:$Out\calculator_test.exe" @Flags
        Invoke-Odin test "$Root\libs\markdown" "-out:$Out\markdown_test.exe" @Flags
    }
    # SDL video state is process-global, so Plays run on one thread.
    'play' {
        Build-Tree-Sitter
        Build-User-Libraries
        Copy-Runtime-Tree
        Invoke-Odin test "$Root\plays" "-out:$Out\plays.exe" '-define:ODIN_TEST_THREADS=1' @Flags
    }
}
