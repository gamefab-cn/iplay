param(
    [Parameter(Mandatory = $true)]
    [string] $SourceDirectory
)

$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true
$revision = "a76729fa37ca7783f81fe190e6dbaf49b2d34cf2"
$assets = Join-Path $PSScriptRoot "../.build/igodot-built"

Push-Location $SourceDirectory
try {
    if ((git rev-parse HEAD) -ne $revision) {
        throw "Expected iGodot Desktop App desktop-v0.1.0-rc4 at $revision."
    }
    $env:BUILD_NAME = "gh"
    scons -j 4 platform=windows target=editor arch=x86_64 lto=none profile=misc/profiles/desktop_app_editor.py
    scons -j 4 platform=windows target=template_release arch=x86_64 windows_subsystem=gui profile=misc/profiles/desktop_app_min.py
    New-Item -ItemType Directory -Force -Path $assets | Out-Null
    Copy-Item bin/godot.windows.editor.x86_64.exe (Join-Path $assets "iGodot_DesktopApp_desktop-v0.1.0-rc4_win64.exe")
    Copy-Item bin/godot.windows.template_release.x86_64.exe (Join-Path $assets "windows_desktop_app_release_x86_64.exe")
} finally {
    Pop-Location
}
