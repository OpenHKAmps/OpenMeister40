#requires -Version 5.1
<#
.SYNOPSIS
    Build and launch one x64 release in a prepared offline Windows guest.
.DESCRIPTION
    See docs/windows-smoke.md. Use a fresh checkout and a disposable profile.
    The default run requires cached dependencies and an interactive desktop.
    -CheckSourceOnly validates the local product without starting a build.
.PARAMETER CheckSourceOnly
    Check this checkout using PowerShell on any host. No SDK or guest
    is needed. Success here gives no evidence of compilation or execution.
.PARAMETER TestDocuments
    Launch with generated local files and check the new test profile after
    shutdown. Editor imports must be protected and must leave the draft active.
#>
[CmdletBinding()]
param(
    [string] $FlutterRoot = $env:FLUTTER_ROOT,
    [switch] $CheckSourceOnly,
    [switch] $TestDocuments,
    [switch] $RunTests,
    [ValidateRange(10, 300)]
    [int] $LaunchTimeoutSeconds = 60
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-SmokeSummary([string] $Message) {
    $line = '{0:u} {1}' -f [DateTime]::UtcNow, $Message
    [IO.File]::AppendAllText($summary, $line + [Environment]::NewLine)
    Write-Host $line
}

function Assert-OfflineGuest {
    if ([Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()) {
        throw 'Disconnect the guest network adapter before running the smoke test.'
    }
}

function Invoke-SmokeFlutter([string[]] $Arguments) {
    Assert-OfflineGuest
    $label = $Arguments -join ' '
    Write-SmokeSummary "START flutter $label"
    $timer = [Diagnostics.Stopwatch]::StartNew()
    # Leave diagnostics on the local console. Never collect a verbose transcript.
    & $flutter --no-version-check --suppress-analytics @Arguments
    $code = $LASTEXITCODE
    if ($code -ne 0) { throw "flutter $label returned $code." }
    Write-SmokeSummary "PASS flutter $label ($($timer.ElapsedMilliseconds) ms)"
}

function Assert-X64Image([string] $Path) {
    # Validate the DOS signature, PE offset, PE signature and COFF machine.
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt16() -ne 0x5A4D) { throw 'Missing DOS signature.' }
        $reader.BaseStream.Position = 0x3C
        $offset = $reader.ReadUInt32()
        if ($offset -lt 64 -or $offset -gt ($reader.BaseStream.Length - 6)) {
            throw 'Invalid PE header offset.'
        }
        $reader.BaseStream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550) { throw 'Missing PE signature.' }
        $machine = $reader.ReadUInt16()
        if ($machine -ne 0x8664) {
            throw ('Expected AMD64. Found COFF machine 0x{0:X4}.' -f $machine)
        }
    } finally {
        $reader.Dispose()
    }
}

# Check source identity before starting any Flutter or compiler process.
function Assert-ProductTree {
    $runner = Get-Content -LiteralPath 'windows\runner\main.cpp' -Raw
    $project = Get-Content -LiteralPath 'windows\CMakeLists.txt' -Raw
    $entry = Get-Content -LiteralPath 'lib\main.dart' -Raw
    $package = Get-Content -LiteralPath 'pubspec.yaml'
    if ($package -cnotcontains ('name: ' + $identity.Binary)) {
        throw "Unexpected package for $Product."
    }
    if (-not $runner.Contains('window.Create(L"' + $identity.Name + '"') -or
        -not $project.Contains('set(BINARY_NAME "' + $identity.Binary + '")')) {
        throw "Windows runner does not match $Product."
    }
    $gate = Get-Content -LiteralPath 'windows\runner\single_instance.cpp' -Raw
    $cmake = Get-Content -LiteralPath 'windows\runner\CMakeLists.txt' -Raw
    $acquire = $runner.IndexOf('instance_gate.Acquire()')
    if ($acquire -lt 0 -or $acquire -ge $runner.IndexOf('flutter::DartProject') -or
        -not $runner.Contains('instance_gate.Publish(window.GetHandle())') -or
        -not $cmake.Contains('"single_instance.cpp"') -or
        -not $cmake.Contains('"advapi32.lib"')) {
        throw 'Missing single-instance startup guard.'
    }
    foreach ($call in 'CreateMutexW', 'CreateFileMappingW', 'SendMessageTimeoutW',
            'AllowSetForegroundWindow', 'SetForegroundWindow') {
        if (-not $gate.Contains($call + '(')) { throw "Missing instance operation $call." }
    }
    $receiver = Get-Content -LiteralPath 'windows\runner\document_product.h'
    $mode = 40
    if ($receiver -cnotcontains "#define OPENMEISTER_DOCUMENT_PRODUCT $mode") {
        throw "Unexpected document receiver for $Product."
    }
    $resource = Get-Content -LiteralPath 'windows\runner\Runner.rc' -Raw
    $expectedStrings = @{
        CompanyName = 'OpenHKAmp contributors'
        ProductName = $identity.Name
        FileDescription = $identity.Description
        OriginalFilename = $identity.Binary + '.exe'
        InternalName = $identity.Binary
    }
    foreach ($field in $expectedStrings.GetEnumerator()) {
        $literal = 'VALUE "{0}", "{1}"' -f $field.Key, $field.Value
        if (-not $resource.Contains($literal)) {
            throw "Unexpected $($field.Key) in the $Product Windows resource."
        }
    }
    if (-not $entry.Contains('runApp(const OpenMeister())')) {
        throw "Unexpected Dart entry point for $Product."
    }
    $idCall = 'SetCurrentProcessExplicitAppUserModelID(L"' + $identity.Bundle + '")'
    if (-not $runner.Contains($idCall)) { throw 'Missing expected AppUserModelID.' }

}

function Assert-FreshProfile {
    $paths = @($productRoot)
    $oldProfile = Join-Path (Split-Path -Parent $profileRoot) 'Glasshead contributors'
    $paths += (Join-Path $oldProfile 'Glasshead')
    $paths += (Join-Path $oldProfile $identity.Name)
    foreach ($path in $paths) {
        if (Test-Path -LiteralPath $path) {
            throw "Existing $Product application data detected. Use a disposable Windows profile."
        }
    }
}

function Test-ProductData([int] $Expected = 2) {
    $marker = Join-Path $productRoot ($identity.Catalog + '\active')
    if (-not [IO.File]::Exists($marker) -or [IO.FileInfo]::new($marker).Length -eq 0) {
        return $false
    }
    if ($TestDocuments) {
        $pattern = '*.gh'
        $folder = Join-Path $productRoot $identity.Catalog
        # Wait through asynchronous file delivery. The Dart verifier checks
        # the exact final count, active marker and contents after shutdown.
        return [IO.Directory]::GetFiles($folder, $pattern).Length -ge $Expected
    }
    return $true
}

function Invoke-DocumentFixture([string[]] $Arguments) {
    Assert-OfflineGuest
    $dart = Join-Path $cache 'dart-sdk\bin\dart.exe'
    & $dart 'tool\windows_documents.dart' @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Document fixture failed during $($Arguments[0])." }
}

function Test-ReleaseWindow([string] $Executable, [string[]] $Files) {
    Assert-OfflineGuest
    Assert-FreshProfile
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $Executable
    $start.WorkingDirectory = [IO.Path]::GetDirectoryName($Executable)
    $start.UseShellExecute = $false
    if ($Files) {
        # Only the first four local paths. File names on Windows cannot
        # contain a quote and none of these paths end in a backslash.
        $start.Arguments = ($Files[0..3] | ForEach-Object { '"' + $_ + '"' }) -join ' '
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    # Retain the actual process object. Never find or stop a process by name.
    $app = [Diagnostics.Process]::Start($start)
    try {
        $stableSince = $null
        do {
            Start-Sleep -Milliseconds 250
            $app.Refresh()
            if ($app.HasExited) { throw "Early exit with code $($app.ExitCode)." }
            $ready = $app.MainWindowHandle -ne [IntPtr]::Zero -and
                $app.MainWindowTitle -ceq $identity.Name -and $app.Responding -and
                (Test-ProductData)
            if ($ready) {
                if ($null -eq $stableSince) { $stableSince = $timer.ElapsedMilliseconds }
                if ($timer.ElapsedMilliseconds - $stableSince -ge 3000) { break }
            } else {
                $stableSince = $null
            }
            if ($timer.Elapsed.TotalSeconds -ge $LaunchTimeoutSeconds) {
                throw "Timed out waiting for the $Product window and expected startup state."
            }
        } while ($true)
        Write-SmokeSummary "PASS $($identity.Name) window and startup state stable for 3 s (ready at $stableSince ms)"
        Assert-OfflineGuest
        $primaryHandle = $app.MainWindowHandle
        if ($Files) { $start.Arguments = '"' + $Files[4] + '"' }
        $secondary = [Diagnostics.Process]::Start($start)
        try {
            if (-not $secondary.WaitForExit(15000)) { throw 'Duplicate launch timed out.' }
            if ($secondary.ExitCode -ne 0) { throw 'Primary rejected duplicate launch.' }
        } finally {
            try {
                if (-not $secondary.HasExited) {
                    $secondary.Kill()
                    if (-not $secondary.WaitForExit(10000)) { throw 'Duplicate cleanup timed out.' }
                }
            } finally {
                $secondary.Dispose()
            }
        }
        if ($TestDocuments) {
            $delivery = [Diagnostics.Stopwatch]::StartNew()
            while (-not (Test-ProductData 3)) {
                if ($delivery.Elapsed.TotalSeconds -ge $LaunchTimeoutSeconds) {
                    throw 'Second document was not delivered to the original window.'
                }
                Start-Sleep -Milliseconds 250
            }
        }
        $app.Refresh()
        if ($app.HasExited -or $app.MainWindowHandle -ne $primaryHandle -or
            $app.MainWindowTitle -cne $identity.Name -or -not $app.Responding) {
            throw 'Original window changed or stopped responding.'
        }
        Write-SmokeSummary 'PASS duplicate exited and original window stayed responsive'
        if (-not $app.CloseMainWindow() -or -not $app.WaitForExit(10000)) {
            throw 'The smoke-test process did not close normally.'
        }
        if ($app.ExitCode -ne 0) { throw "Unexpected exit code $($app.ExitCode)." }
        Write-SmokeSummary 'PASS normal window close and exit code 0'
    } finally {
        try {
            if (-not $app.HasExited) {
                $app.Kill()
                Write-SmokeSummary 'Cleanup required forced termination of the test process.'
                if (-not $app.WaitForExit(10000)) { throw 'Process cleanup timed out.' }
            }
        } finally {
            $app.Dispose()
        }
    }
}

$Product = 'gm40'
$identity = @{
    Name = 'OpenMeister'
    Binary = 'openmeister40'
    Description = 'OpenMeister amplifier editor'
    Bundle = 'org.openhkamp.openmeister40'
    Catalog = 'memories'
}

$root = Split-Path -Parent $PSScriptRoot
if ($CheckSourceOnly) {
    if ($RunTests) { throw 'Use -RunTests only for a full Windows run.' }
    if ($TestDocuments) { throw 'Use -TestDocuments only for a full Windows run.' }
    Push-Location -LiteralPath $root
    try {
        Assert-ProductTree
        Write-Output "PASS $Product Windows source identity only"
    } finally {
        Pop-Location
    }
    return
}

if ($env:OS -ne 'Windows_NT' -or -not [Environment]::UserInteractive) {
    throw 'An interactive Windows desktop is required.'
}
Assert-OfflineGuest
if (-not $FlutterRoot) {
    $FlutterRoot = Split-Path -Parent (Split-Path -Parent (Get-Command flutter.bat -CommandType Application).Source)
}
$flutter = (Resolve-Path -LiteralPath (Join-Path $FlutterRoot 'bin\flutter.bat')).ProviderPath
$cache = Join-Path (Split-Path -Parent $flutter) 'cache'
$build = Join-Path $root 'build'
$target = Join-Path $build 'windows\x64'
$release = Join-Path $target 'runner\Release'
$profileRoot = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'OpenHKAmp contributors'
$productRoot = Join-Path $profileRoot $identity.Name
$executableName = $identity.Binary + '.exe'
$null = [IO.Directory]::CreateDirectory($build)
$summary = Join-Path $build ('windows-smoke-{0}-{1}.log' -f $Product, [Guid]::NewGuid().ToString('N'))
Write-Host "Local summary: $summary"

$previousArch = $env:FLUTTER_HOST_ARCH
$previousAnalytics = $env:FLUTTER_SUPPRESS_ANALYTICS
Push-Location -LiteralPath $root
try {
    $phase = 'preflight'
    $env:FLUTTER_HOST_ARCH = 'x64'
    $env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
    if (Test-Path -LiteralPath $target) { throw 'Use a fresh tree without build\windows\x64.' }
    Write-SmokeSummary "START $Product $($identity.Name) $executableName"
    Assert-ProductTree
    Assert-FreshProfile
    $sdk = Get-Content -Raw -LiteralPath (Join-Path $cache 'flutter.version.json') | ConvertFrom-Json
    if ($sdk.frameworkVersion -ne '3.50.4' -or
        $sdk.frameworkRevision -ne 'fd84ba6db81a704a5cc59ea539c3ecc244c930b3') {
        throw 'Expected the pinned Flutter 3.50.4 SDK. See docs/windows-smoke.md.'
    }
    Assert-X64Image (Join-Path $cache 'dart-sdk\bin\dart.exe')
    $lock = (Get-FileHash -Algorithm SHA256 -LiteralPath 'pubspec.lock').Hash
    Write-SmokeSummary "PASS Windows build $([Environment]::OSVersion.Version.Build), Flutter 3.50.4, x64 Dart $($sdk.dartSdkVersion)"
    Write-SmokeSummary "SHA256 pubspec.lock $lock"

    $phase = 'dependencies'
    Invoke-SmokeFlutter @('pub', 'get', '--offline', '--enforce-lockfile')
    $phase = 'analysis'
    Invoke-SmokeFlutter @('analyze', '--no-pub')
    if ($RunTests) {
        $phase = 'tests'
        Invoke-SmokeFlutter @('test', '--no-pub', '-j', '2')
    } else {
        Write-SmokeSummary 'SKIP host tests (use -RunTests)'
    }
    $phase = 'build'
    Invoke-SmokeFlutter @('build', 'windows', '--release', '--no-pub', '--target=lib/main.dart')
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath 'pubspec.lock').Hash -ne $lock) {
        throw 'Dependency lock changed during the run.'
    }

    $phase = 'bundle'
    $cmake = Get-Content -LiteralPath (Join-Path $target 'CMakeCache.txt')
    if ($cmake -notcontains 'CMAKE_GENERATOR_PLATFORM:INTERNAL=x64' -or
        -not ($cmake -match '^CMAKE_GENERATOR:INTERNAL=Visual Studio ')) {
        throw 'Expected the Visual Studio generator with target platform x64.'
    }
    # Flutter generates one shared library per native Windows plugin.
    # FFI-only entries are separate and need not supply a registration DLL.
    $plugins = Get-Content -Raw -LiteralPath 'windows\flutter\generated_plugins.cmake'
    if ($plugins -notmatch '(?s)list\(APPEND FLUTTER_PLUGIN_LIST\s*([^)]*)\)') {
        throw 'Cannot read generated Windows plugin list.'
    }
    $images = @($executableName, 'flutter_windows.dll')
    foreach ($plugin in ($Matches[1].Trim() -split '\s+')) {
        if (-not $plugin) { continue }
        if ($plugin -notmatch '^[a-z0-9_]+$') { throw 'Invalid plugin name.' }
        $images += ($plugin + '_plugin.dll')
    }
    $dataFiles = @('data\app.so', 'data\icudtl.dat', 'data\flutter_assets\AssetManifest.bin')
    foreach ($item in ($images + $dataFiles)) {
        $phase = "bundle $item"
        $path = Join-Path $release $item
        if ((Get-Item -LiteralPath $path).Length -le 0) { throw "Empty file $item." }
        if ($item -in $images) { Assert-X64Image $path }
        $digest = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
        Write-SmokeSummary "SHA256 $item $digest"
    }

    $phase = 'version resource'
    $exe = Join-Path $release $executableName
    $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
    $spec = Get-Content -Raw -LiteralPath 'pubspec.yaml'
    if ($spec -notmatch '(?m)^version:\s+([0-9]+\.[0-9]+\.[0-9]+\+[0-9]+)\s*$') {
        throw 'Expected a numeric version and build number in pubspec.yaml.'
    }
    $expectedVersion = $Matches[1]
    if ($version.ProductName -cne $identity.Name -or
        $version.FileDescription -cne $identity.Description -or
        $version.InternalName -cne $identity.Binary -or
        $version.CompanyName -cne 'OpenHKAmp contributors' -or
        $version.OriginalFilename -cne $executableName -or
        $version.IsDebug -or $version.ProductVersion -cne $expectedVersion) {
        throw 'Unexpected release version resource.'
    }
    if ($identity.Bundle) {
        # The local runner embeds the explicit AppUserModelID as a wide literal.
        $imageText = [Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($exe))
        if (-not $imageText.Contains($identity.Bundle)) {
            throw 'Expected AppUserModelID is missing from the Windows runner.'
        }
        Write-SmokeSummary "PASS embedded AppUserModelID $($identity.Bundle)"
    }
    Write-SmokeSummary "PASS x64 release $($identity.Name) $($version.ProductVersion)"
    $files = @()
    if ($TestDocuments) {
        $phase = 'document inputs'
        $documents = Join-Path $build ('startup-' + [Guid]::NewGuid().ToString('N'))
        Invoke-DocumentFixture @('create', $documents)
        $files = @(Get-ChildItem -LiteralPath $documents -File | Sort-Object Name |
            ForEach-Object { $_.FullName })
        if ($files.Count -ne 5) { throw 'Expected exactly five generated input files.' }
    }
    $phase = 'launch'
    Test-ReleaseWindow -Executable $exe -Files $files
    if ($TestDocuments) {
        $phase = 'document readback'
        Invoke-DocumentFixture @('verify', $documents, $productRoot)
        Write-SmokeSummary "PASS $Product document startup and unchanged source files"
    } else {
        Write-SmokeSummary 'SKIP document startup (use -TestDocuments)'
    }
    Write-SmokeSummary 'PASS Windows smoke test'
} catch {
    Write-SmokeSummary "FAIL $phase"
    throw
} finally {
    $env:FLUTTER_HOST_ARCH = $previousArch
    $env:FLUTTER_SUPPRESS_ANALYTICS = $previousAnalytics
    Pop-Location
}
