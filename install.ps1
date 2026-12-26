# minecut installer for Windows.
#
#   irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
#
# To uninstall:
#   $env:MINECUT_UNINSTALL=1; irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
#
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

  $Script = Join-Path $env:APPDATA "Blackmagic Design\DaVinci Resolve\Support\Fusion\Scripts\Utility\minecut.lua"
  $Shortcut = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\minecut.lnk"
  $App = Join-Path $Home_ "desktop"
  if (Get-Process -Name minecut -ErrorAction SilentlyContinue) { Fail "Quit minecut and let any analysis finish, then try again." }
  if ($env:MINECUT_UNINSTALL) {
    Remove-Item Env:MINECUT_UNINSTALL
    foreach ($Path in $Plugin, $Home_, $OldScript, $Script, $Shortcut) { if (Test-Path $Path) { Remove-Item -Recurse -Force $Path } }
    Write-Host "minecut removed."
    return
  }

  $Node = Join-Path $Support "Developer\Workflow Integrations\Examples\SamplePlugin\WorkflowIntegration.node"
  $Resolve = Join-Path $env:ProgramFiles "Blackmagic Design\DaVinci Resolve"
  if (-not (Test-Path "$Resolve\Resolve.exe")) { Fail "Install DaVinci Resolve in Program Files first." }
  $Studio = Test-Path "$Resolve\Electron\electron.exe"
  if ($Studio -and -not (Test-Path $Node)) { Fail "Resolve Studio is missing WorkflowIntegration.node. Reinstall Resolve Studio." }
  $Edition = if ($Studio) { "resolve" } else { "desktop" }
  Write-Host "Installing minecut ($Edition)..."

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

  $Tmp = Join-Path ([IO.Path]::GetTempPath()) ("minecut-" + [Guid]::NewGuid())
  New-Item -ItemType Directory $Tmp | Out-Null
  try {
    $ArchiveName = "minecut-$Edition-x86_64-pc-windows-msvc.zip"
    if ($env:MINECUT_DIST) {
      $Zip = Join-Path $env:MINECUT_DIST $ArchiveName
    } else {
      $Zip = Join-Path $Tmp "minecut.zip"
      Invoke-WebRequest "https://github.com/$Repo/releases/download/v0.3.1/$ArchiveName" -OutFile $Zip -UseBasicParsing
    }
    Expand-Archive $Zip -DestinationPath $Tmp
    $Resources = if ($Studio) { $Tmp } else { Join-Path $Tmp "desktop\resources\app" }

    # Block icons are Mojang's, so they come from Mojang: the textures inside the game.
    Write-Host "Downloading block icons from Mojang..."
    $Jar = "a7e5a6024bfd3cd614625aa05629adf760020304" # Minecraft 1.21.4
    $JarFile = Join-Path $Tmp "client.jar"
    try { Invoke-WebRequest "https://piston-data.mojang.com/v1/objects/$Jar/client.jar" -OutFile $JarFile -UseBasicParsing }
    catch { Fail "Download failed. Check your internet connection and try again." }
    if ((Get-FileHash $JarFile -Algorithm SHA1).Hash -ne $Jar) { Fail "The icon download is damaged. Run this installer again." }
    $Icons = Join-Path $Home_ "icons"
    New-Item -ItemType Directory -Force $Icons | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $Archive = [IO.Compression.ZipFile]::OpenRead($JarFile)
    try {
      foreach ($Name in Get-Content (Join-Path $Resources "panel\icons.txt")) {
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

    if (Test-Path $OldScript) { Remove-Item -Force $OldScript }
    if ($Studio) {
      Copy-Item $Node (Join-Path $Tmp "panel")
      New-Item -ItemType Directory -Force $Plugins | Out-Null
      if (Test-Path $Plugin) { Remove-Item -Recurse -Force $Plugin }
      Copy-Item -Recurse (Join-Path $Tmp "panel") $Plugin
      foreach ($Path in $Script, $Shortcut) { if (Test-Path $Path) { Remove-Item -Force $Path } }
      if (Test-Path $App) { Remove-Item -Recurse -Force $App }
      Write-Host "minecut is installed. Restart Resolve Studio and choose Workspace > Workflow Integrations > minecut."
    } else {
      New-Item -ItemType Directory -Force (Split-Path $Script), (Split-Path $Shortcut) | Out-Null
      Copy-Item "$Resources\app\minecut.lua" $Script -Force
      if (Test-Path $App) { Remove-Item -Recurse -Force $App }
      Move-Item "$Tmp\desktop" $App
      $Link = (New-Object -ComObject WScript.Shell).CreateShortcut($Shortcut)
      $Link.TargetPath = "$App\minecut.exe"
      $Link.Save()
      Write-Host "minecut is installed. Open minecut from Start, restart Resolve and choose Workspace > Scripts > minecut."
    }
  } finally { Remove-Item -Recurse -Force $Tmp }
}

Install-Minecut
