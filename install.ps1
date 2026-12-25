# minecut installer for Windows.
#
#   irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
#
# To uninstall:
#   $env:MINECUT_UNINSTALL=1; irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
#
# Same steps as install.sh: ffmpeg (via winget if missing), the engine in
# %USERPROFILE%\.minecut\engine, the panel in Resolve's Workflow Integration
# Plugins folder, and tools.json with absolute ffmpeg paths.

# Everything runs inside a function: with `irm | iex`, `exit` would close the
# user's PowerShell window, so errors throw and the window stays open.
function Fail($msg) { throw "minecut: $msg" }

function Install-Minecut {
  $ErrorActionPreference = "Stop"
  $ProgressPreference = "SilentlyContinue"

  $Repo = "Microck/minecut-resolve"
  $Home_ = if ($env:MINECUT_HOME) { $env:MINECUT_HOME } else { Join-Path $env:USERPROFILE ".minecut" }
  $Support = Join-Path $env:PROGRAMDATA "Blackmagic Design\DaVinci Resolve\Support"
  $Plugins = Join-Path $Support "Workflow Integration Plugins"
  $Plugin = Join-Path $Plugins "dev.micr.minecut"
  $OldScript = Join-Path $env:APPDATA "Blackmagic Design\DaVinci Resolve\Support\Fusion\Scripts\Edit\minecut.lua"

  if ($env:MINECUT_UNINSTALL) {
    Remove-Item Env:MINECUT_UNINSTALL
    foreach ($Path in $Plugin, $Home_, $OldScript) { if (Test-Path $Path) { Remove-Item -Recurse -Force $Path } }
    Write-Host "minecut removed."
    return
  }

  $Node = Join-Path $Support "Developer\Workflow Integrations\Examples\SamplePlugin\WorkflowIntegration.node"
  if (-not (Test-Path $Node)) { Fail "DaVinci Resolve is missing or too old. Install DaVinci Resolve Studio 19 or newer, then run this installer again." }

  Write-Host "Installing minecut..."

  # 1. ffmpeg and ffprobe. winget does not refresh PATH in this window, so
  # also look where winget puts them.
  function Find-Tool($name) {
    $cmd = Get-Command "$name.exe" -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $link = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$name.exe"
    if (Test-Path $link) { return $link }
    $pkg = Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages") -Filter "$name.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pkg) { return $pkg.FullName }
    return $null
  }
  if (-not (Find-Tool "ffmpeg") -or -not (Find-Tool "ffprobe")) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
      Fail "ffmpeg is missing and winget is not available. Install ffmpeg from https://www.gyan.dev/ffmpeg/builds/, add it to PATH, then run this installer again."
    }
    Write-Host "Installing ffmpeg with winget..."
    winget install --id Gyan.FFmpeg -e --accept-source-agreements --accept-package-agreements | Out-Null
  }
  $Ffmpeg = Find-Tool "ffmpeg"; $Ffprobe = Find-Tool "ffprobe"
  if (-not $Ffmpeg -or -not $Ffprobe) { Fail "ffmpeg still not found. Close this window, open a new PowerShell window, and run the installer again." }

  # 2. Engine and panel from the latest release
  $Tmp = Join-Path ([IO.Path]::GetTempPath()) ("minecut-" + [Guid]::NewGuid())
  New-Item -ItemType Directory $Tmp | Out-Null
  Write-Host "Downloading minecut..."
  $Zip = Join-Path $Tmp "minecut.zip"
  try { Invoke-WebRequest "https://github.com/$Repo/releases/latest/download/minecut-resolve-x86_64-pc-windows-msvc.zip" -OutFile $Zip -UseBasicParsing }
  catch { Fail "Download failed. Check your internet connection and try again." }
  Expand-Archive $Zip -DestinationPath $Tmp

  # Block icons are Mojang's, so they come from Mojang: the textures inside the game.
  Write-Host "Downloading block icons from Mojang..."
  $Jar = "a7e5a6024bfd3cd614625aa05629adf760020304" # Minecraft 1.21.4
  $JarFile = Join-Path $Tmp "client.jar"
  try { Invoke-WebRequest "https://piston-data.mojang.com/v1/objects/$Jar/client.jar" -OutFile $JarFile -UseBasicParsing }
  catch { Fail "Download failed. Check your internet connection and try again." }
  if ((Get-FileHash $JarFile -Algorithm SHA1).Hash -ne $Jar) { Fail "The icon download is damaged. Run this installer again." }
  $Icons = Join-Path $Tmp "panel\icons"
  New-Item -ItemType Directory -Force $Icons | Out-Null
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $Archive = [IO.Compression.ZipFile]::OpenRead($JarFile)
  try {
    foreach ($Name in Get-Content (Join-Path $Tmp "panel\icons.txt")) {
      $Entry = $Archive.GetEntry("assets/minecraft/textures/block/$Name.png")
      [IO.Compression.ZipFileExtensions]::ExtractToFile($Entry, (Join-Path $Icons "$Name.png"), $true)
    }
  } finally { $Archive.Dispose() }

  $Engine = Join-Path $Home_ "engine"
  New-Item -ItemType Directory -Force $Engine | Out-Null
  Copy-Item -Force (Join-Path $Tmp "minecut.exe") $Engine
  & (Join-Path $Engine "minecut.exe") --version | Out-Null
  if ($LASTEXITCODE -ne 0) { Fail "The engine does not start on this computer. Open an issue at https://github.com/$Repo/issues" }

  # No BOM: JSON.parse in the panel would reject it.
  $Tools = @{ ffmpeg = $Ffmpeg; ffprobe = $Ffprobe } | ConvertTo-Json
  [IO.File]::WriteAllText((Join-Path $Home_ "tools.json"), $Tools, (New-Object Text.UTF8Encoding $false))

  # 3. Panel, with the connector module from this computer's own copy of Resolve
  Copy-Item $Node (Join-Path $Tmp "panel")
  try {
    New-Item -ItemType Directory -Force $Plugins | Out-Null
    if (Test-Path $Plugin) { Remove-Item -Recurse -Force $Plugin }
    Copy-Item -Recurse (Join-Path $Tmp "panel") $Plugin
  } catch { Fail "Windows did not allow writing to Resolve's plugin folder. Open PowerShell as administrator and run the installer again." }
  if (Test-Path $OldScript) { Remove-Item -Force $OldScript }
  Remove-Item -Recurse -Force $Tmp

  Write-Host ""
  Write-Host "minecut is installed." -ForegroundColor Green
  Write-Host ""
  Write-Host "In DaVinci Resolve Studio:"
  Write-Host "  1. Restart Resolve if it is open."
  Write-Host "  2. Put your Minecraft recording on a timeline."
  Write-Host "  3. Choose Workspace > Workflow Integrations > minecut."
}

Install-Minecut
