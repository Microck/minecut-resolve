# minecut installer for Windows.
#
#   irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
#
# To uninstall:
#   $env:MINECUT_UNINSTALL=1; irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
#
# Same steps as install.sh: ffmpeg (via winget if missing), the engine binary
# in %USERPROFILE%\.minecut\engine, minecut.lua into Resolve's Scripts\Edit
# folder, and tools.json with absolute ffmpeg paths.

# Everything runs inside a function: with `irm | iex`, `exit` would close the
# user's PowerShell window, so errors throw and the window stays open.
function Fail($msg) { throw "minecut: $msg" }

function Install-Minecut {
  $ErrorActionPreference = "Stop"
  $ProgressPreference = "SilentlyContinue"

  $Repo = "Microck/minecut-resolve"
  $Home_ = if ($env:MINECUT_HOME) { $env:MINECUT_HOME } else { Join-Path $env:USERPROFILE ".minecut" }
  $ScriptsDir = Join-Path $env:APPDATA "Blackmagic Design\DaVinci Resolve\Support\Fusion\Scripts\Edit"

  if ($env:MINECUT_UNINSTALL -or $args -contains "-Uninstall") {
    Remove-Item Env:MINECUT_UNINSTALL -ErrorAction SilentlyContinue
    Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $ScriptsDir "minecut.lua"), (Join-Path $ScriptsDir "minecut.py")
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $Home_
    Write-Host "minecut removed."
    return
  }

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

  # 2. Engine binary and Resolve script from the latest release
  $Tmp = Join-Path ([IO.Path]::GetTempPath()) ("minecut-" + [Guid]::NewGuid())
  New-Item -ItemType Directory $Tmp | Out-Null
  Write-Host "Downloading minecut..."
  $Zip = Join-Path $Tmp "minecut.zip"
  try { Invoke-WebRequest "https://github.com/$Repo/releases/latest/download/minecut-resolve-x86_64-pc-windows-msvc.zip" -OutFile $Zip -UseBasicParsing }
  catch { Fail "Download failed. Check your internet connection and try again." }
  Expand-Archive $Zip -DestinationPath $Tmp

  $Engine = Join-Path $Home_ "engine"
  New-Item -ItemType Directory -Force $Engine | Out-Null
  Copy-Item -Force (Join-Path $Tmp "minecut.exe") $Engine
  & (Join-Path $Engine "minecut.exe") --help | Out-Null
  if ($LASTEXITCODE -ne 0) { Fail "The engine does not start on this computer. Open an issue at https://github.com/$Repo/issues" }

  # 3. Tool paths. tools.json belongs to the installer; your own settings go
  # in minecut.json, which is never touched. No BOM: Lua's JSON reader and
  # Windows PowerShell's UTF8 encoding do not mix.
  $Tools = @{ ffmpeg = $Ffmpeg; ffprobe = $Ffprobe } | ConvertTo-Json
  [IO.File]::WriteAllText((Join-Path $Home_ "tools.json"), $Tools, (New-Object Text.UTF8Encoding $false))

  # 4. Resolve script
  New-Item -ItemType Directory -Force $ScriptsDir | Out-Null
  Copy-Item -Force (Join-Path $Tmp "minecut.lua") $ScriptsDir
  Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $ScriptsDir "minecut.py")
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $Tmp

  Write-Host ""
  Write-Host "minecut is installed." -ForegroundColor Green
  Write-Host ""
  Write-Host "In DaVinci Resolve:"
  Write-Host "  1. Restart Resolve if it is open."
  Write-Host "  2. Put your Minecraft clip on a timeline (Edit page)."
  Write-Host "  3. Choose Workspace > Scripts > Edit > minecut, then Analyze, then Create timeline."
}

Install-Minecut @args
