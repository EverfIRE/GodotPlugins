# Windows x64 and Android builds. Run with PowerShell 7, CMake and Visual Studio C++ Build Tools.
# ./build.ps1 -Target All [-Bindings C:/src/godot-cpp] [-Stage C:/out]
param(
    [ValidateSet('Windows','arm64-v8a','x86_64','All')][string]$Target='All',
    [string]$Bindings='',
    [string]$Stage=(Join-Path $PSScriptRoot '.'),
    [string]$BuildRoot=(Join-Path $PSScriptRoot '.build'),
    [int]$Jobs=12
)
$ErrorActionPreference='Stop'
$cmake=(Get-Command cmake -CommandType Application | Select-Object -First 1).Source
$platforms=if ($Target -eq 'All') { 'Windows','arm64-v8a','x86_64' } else { $Target }
$common=@('-DCMAKE_BUILD_TYPE=Release','-DCMAKE_POLICY_VERSION_MINIMUM=3.10')
if ($Bindings) {
    $common += "-DFETCHCONTENT_SOURCE_DIR_GODOTCPP=$((Resolve-Path -LiteralPath $Bindings).Path)"
}
foreach ($abi in $platforms) {
    $dest=[IO.Path]::GetFullPath((Join-Path $BuildRoot $abi))
    $options=@()
    if ($abi -eq 'Windows') {
        $vswhere=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
        $vs=& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if (-not $vs) {throw 'Visual Studio C++ tools missing'}
        $version=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationVersion).Split('.')[0]
        $generator=@{'18'='Visual Studio 18 2026';'17'='Visual Studio 17 2022'}[$version]
        $options=@('-G',$generator,'-A','x64')
    } else {
        $ndk=$env:NDK_ROOT
        if(-not $ndk) { $ndk=Join-Path $env:ANDROID_HOME 'ndk/27.2.12479018' }
        $ninja=Get-Command ninja -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
        if(-not $ninja) { $ninja=Join-Path $env:ANDROID_HOME 'cmake/3.22.1/bin/ninja.exe' }
        $options=@('-G','Ninja',"-DCMAKE_MAKE_PROGRAM=$ninja","-DCMAKE_TOOLCHAIN_FILE=$ndk/build/cmake/android.toolchain.cmake",
           "-DANDROID_ABI=$abi",'-DANDROID_PLATFORM=android-24','-DANDROID_STL=c++_static','-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON')
    }
    & $cmake -S $PSScriptRoot -B $dest @common @options
    if ($LASTEXITCODE) {throw "Configure $abi failed"}
    & $cmake --build $dest --config Release --parallel $Jobs
    if ($LASTEXITCODE) {throw "Build $abi failed"}
    & $cmake --install $dest --config Release --prefix ([IO.Path]::GetFullPath($Stage))
    if ($LASTEXITCODE) {throw "Stage $abi failed"}
}
