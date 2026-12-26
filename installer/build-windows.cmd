@echo off
setlocal
cd /d "%~dp0.."
for /f "usebackq tokens=*" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -find MSBuild\Current\Bin\Roslyn\csc.exe`) do set "csc=%%i"
if not defined csc exit /b 1
"%csc%" /nologo /target:winexe /platform:x64 /optimize /win32icon:assets\minecut.ico /out:dist\link.exe installer\link.cs || exit /b 1
"%csc%" /nologo /target:winexe /platform:x64 /optimize /codepage:65001 /win32icon:assets\minecut.ico ^
  /reference:System.IO.Compression.dll,System.IO.Compression.FileSystem.dll,System.Web.Extensions.dll ^
  /resource:assets\minecut.ico,minecut.ico ^
  /resource:dist\minecut-desktop-x86_64-pc-windows-msvc.zip,desktop.zip ^
  /resource:dist\minecut-resolve-x86_64-pc-windows-msvc.zip,resolve.zip ^
  /resource:dist\link.exe,link.exe /out:dist\minecut-setup.exe installer\setup.cs || exit /b 1
