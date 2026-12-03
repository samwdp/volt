# Rebuilds the User Library DLL into the parent directory (next to volt.exe).
# Used from a shipped User Source Tree: open this folder as a Project Workspace and run workspace.compile.
param()
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$OutDir = Split-Path $Root -Parent
$Odin = if ($env:ODIN) { $env:ODIN } else { 'C:\tools\odin\odin.exe' }
$Out = Join-Path $OutDir 'user.dll'
# Relative imports (`sdk`, `lang`, `../sdk`) — no `-collection:user` needed for a shipped User Source Tree.
& $Odin build $Root '-build-mode:dll' "-out:$Out" '-vet' '-strict-style'
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host "Built $Out"
