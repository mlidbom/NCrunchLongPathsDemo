# What the three scripts beside this module share: where NCrunch is installed on this machine, how to read and change
# a program's application manifest, and the record of what was changed.
#
# Runs in Windows PowerShell 5.1 and in PowerShell 7. Needs nothing beyond Windows and the .NET Framework.

Set-StrictMode -Version 2.0

$script:LongPathAwareNamespace = 'http://schemas.microsoft.com/SMI/2016/WindowsSettings'
$script:AsmV3Namespace = 'urn:schemas-microsoft-com:asm.v3'
$script:SideBySideKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\SideBySide'
# Each installation's changes are recorded in this file in its folder; Windows' PreferExternalManifest in the same file
# under %ProgramData%\NCrunchLongPathSupport.
$script:RecordFileName = 'NCrunchLongPathSupport.changes.csv'
$script:WindowsRecordFolder = Join-Path $env:ProgramData 'NCrunchLongPathSupport'
$script:OriginalSuffix = '.original'
$script:ExternalManifestMarker = 'Written by Add-NCrunchLongPathSupport.ps1'

if (-not ('NCrunchLongPathSupport.EmbeddedManifest' -as [type])) {
    # C# 5, so that Windows PowerShell 5.1's compiler takes it.
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace NCrunchLongPathSupport
{
    public class ManifestResource
    {
        public int Id;
        public ushort Language;
        public byte[] Bytes;
    }

    /// <summary>Reads and replaces the application manifest embedded in a program, through Windows' resource functions.</summary>
    public static class EmbeddedManifest
    {
        const uint LoadAsDataFile = 0x2, LoadAsImageResource = 0x20;
        static readonly IntPtr ManifestType = (IntPtr)24;

        delegate bool EnumNameCallback(IntPtr module, IntPtr type, IntPtr name, IntPtr parameter);
        delegate bool EnumLanguageCallback(IntPtr module, IntPtr type, IntPtr name, ushort language, IntPtr parameter);

        [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryEx(string file, IntPtr reserved, uint flags);
        [DllImport("kernel32", SetLastError = true)] static extern bool FreeLibrary(IntPtr module);
        [DllImport("kernel32", SetLastError = true)] static extern bool EnumResourceNames(IntPtr module, IntPtr type, EnumNameCallback callback, IntPtr parameter);
        [DllImport("kernel32", SetLastError = true)] static extern bool EnumResourceLanguages(IntPtr module, IntPtr type, IntPtr name, EnumLanguageCallback callback, IntPtr parameter);
        [DllImport("kernel32", SetLastError = true)] static extern IntPtr FindResourceEx(IntPtr module, IntPtr type, IntPtr name, ushort language);
        [DllImport("kernel32", SetLastError = true)] static extern IntPtr LoadResource(IntPtr module, IntPtr resource);
        [DllImport("kernel32", SetLastError = true)] static extern IntPtr LockResource(IntPtr data);
        [DllImport("kernel32", SetLastError = true)] static extern uint SizeofResource(IntPtr module, IntPtr resource);
        [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr BeginUpdateResource(string file, bool deleteExisting);
        [DllImport("kernel32", SetLastError = true)] static extern bool UpdateResource(IntPtr update, IntPtr type, IntPtr name, ushort language, byte[] data, uint size);
        [DllImport("kernel32", SetLastError = true)] static extern bool EndUpdateResource(IntPtr update, bool discard);

        /// <summary>The program's manifest with the lowest numeric id, which is the one Windows applies to a program (id 1), or null.</summary>
        public static ManifestResource Read(string file)
        {
            IntPtr module = LoadLibraryEx(file, IntPtr.Zero, LoadAsDataFile | LoadAsImageResource);
            if (module == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), file);
            try
            {
                var found = new List<ManifestResource>();
                EnumLanguageCallback onLanguage = delegate(IntPtr m, IntPtr type, IntPtr name, ushort language, IntPtr p)
                {
                    IntPtr resource = FindResourceEx(m, type, name, language);
                    uint size = SizeofResource(m, resource);
                    var bytes = new byte[size];
                    Marshal.Copy(LockResource(LoadResource(m, resource)), bytes, 0, (int)size);
                    found.Add(new ManifestResource { Id = (int)name, Language = language, Bytes = bytes });
                    return true;
                };
                EnumNameCallback onName = delegate(IntPtr m, IntPtr type, IntPtr name, IntPtr p)
                {
                    if (((long)name >> 16) == 0) EnumResourceLanguages(m, type, name, onLanguage, IntPtr.Zero);
                    return true;
                };
                EnumResourceNames(module, ManifestType, onName, IntPtr.Zero);
                ManifestResource first = null;
                foreach (var manifest in found) if (first == null || manifest.Id < first.Id) first = manifest;
                return first;
            }
            finally { FreeLibrary(module); }
        }

        /// <summary>Replaces the manifest with this id and language in the program's resources.</summary>
        public static void Replace(string file, int id, ushort language, byte[] bytes)
        {
            IntPtr update = BeginUpdateResource(file, false);
            if (update == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "BeginUpdateResource " + file);
            if (!UpdateResource(update, ManifestType, (IntPtr)id, language, bytes, (uint)bytes.Length))
            {
                int error = Marshal.GetLastWin32Error();
                EndUpdateResource(update, true);
                throw new Win32Exception(error, "UpdateResource " + file);
            }
            if (!EndUpdateResource(update, false)) throw new Win32Exception(Marshal.GetLastWin32Error(), "EndUpdateResource " + file);
        }
    }
}
'@
}

function Get-NCrunchInstallation {
    <#
    .SYNOPSIS
    Every NCrunch installation on this machine: the console tool, the grid node server, the extension of each Visual
    Studio, and the plugin of each Rider, with the folder its programs are in.
    #>
    $found = New-Object System.Collections.Generic.List[object]
    $programFiles = @(${env:ProgramFiles(x86)}, $env:ProgramFiles) | Where-Object { $_ } | Select-Object -Unique
    foreach ($root in $programFiles) {
        foreach ($product in 'NCrunch Console Tool', 'NCrunch Grid Node Server') {
            $folder = Join-Path $root "Remco Software\$product"
            if (Test-Path -LiteralPath $folder) { $found.Add((New-Installation ($product -replace '^NCrunch ' -replace ' ', '') $folder)) }
        }
        $visualStudios = Join-Path $root 'Microsoft Visual Studio'
        if (Test-Path -LiteralPath $visualStudios) {
            Get-ChildItem -LiteralPath $visualStudios -Directory | ForEach-Object {
                $version = $_.Name
                Get-ChildItem -LiteralPath $_.FullName -Directory | ForEach-Object {
                    $edition = $_.Name
                    $remco = Join-Path $_.FullName 'Common7\IDE\Extensions\Remco Software'
                    if (Test-Path -LiteralPath $remco) {
                        Get-ChildItem -LiteralPath $remco -Directory -Filter 'NCrunch*' | ForEach-Object {
                            $found.Add((New-Installation "VisualStudio$version$edition" $_.FullName))
                        }
                    }
                }
            }
        }
    }
    $jetBrains = Join-Path $env:APPDATA 'JetBrains'
    if (Test-Path -LiteralPath $jetBrains) {
        Get-ChildItem -LiteralPath $jetBrains -Directory -Filter 'Rider*' | ForEach-Object {
            $plugin = Join-Path $_.FullName 'plugins\ncrunchforrider'
            if (Test-Path -LiteralPath $plugin) { $found.Add((New-Installation $_.Name $plugin)) }
        }
    }
    $found
}

function New-Installation([string] $name, [string] $folder) {
    $sample = Get-ChildItem -LiteralPath $folder -Filter 'nCrunch.EngineHost48.x64.exe' -Recurse -File | Select-Object -First 1
    [pscustomobject]@{
        Name    = $name
        Version = if ($sample) { $sample.VersionInfo.FileVersion } else { 'unknown' }
        Folder  = $folder
    }
}

function Resolve-NCrunchInstallation([string] $nameOrFolder) {
    if (Test-Path -LiteralPath $nameOrFolder -PathType Container) { return (New-Installation (Split-Path $nameOrFolder -Leaf) (Resolve-Path -LiteralPath $nameOrFolder).ProviderPath) }
    $all = @(Get-NCrunchInstallation)
    $match = @($all | Where-Object { $_.Name -eq $nameOrFolder })
    if ($match.Count -ne 1) { throw "No NCrunch installation named '$nameOrFolder'. The installations here: $(($all | ForEach-Object Name) -join ', ')." }
    $match[0]
}

function Get-TargetFramework([string] $file) {
    $text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($file))
    $attribute = [regex]::Match($text, '\.NET(Framework|CoreApp),Version=v[0-9.]+')
    if ($attribute.Success) { return $attribute.Value }
    if ([regex]::IsMatch($text, 'v2\.0\.50727')) { return '.NET Framework 2.0 to 3.5' }
    if ([regex]::IsMatch($text, 'BSJB')) { return '.NET (no target framework attribute)' }
    'native'
}

function ConvertFrom-ManifestBytes([byte[]] $bytes) {
    $text = [Text.Encoding]::UTF8.GetString($bytes).Trim([char]0xFEFF, [char]0, ' ', "`r", "`n", "`t")
    [xml] $text
}

function ConvertTo-ManifestBytes([xml] $document) {
    $settings = New-Object System.Xml.XmlWriterSettings
    $settings.Indent = $true
    $settings.Encoding = New-Object System.Text.UTF8Encoding($false)
    $stream = New-Object System.IO.MemoryStream
    $writer = [System.Xml.XmlWriter]::Create($stream, $settings)
    $document.Save($writer)
    $writer.Dispose()
    $stream.ToArray()
}

function Test-DeclaresLongPathAware([xml] $document) {
    if ($null -eq $document) { return $false }
    $namespaces = New-Object System.Xml.XmlNamespaceManager($document.NameTable)
    $namespaces.AddNamespace('ws', $script:LongPathAwareNamespace)
    $declaration = $document.SelectSingleNode('//ws:longPathAware', $namespaces)
    $null -ne $declaration -and $declaration.InnerText.Trim() -eq 'true'
}

function Add-LongPathAwareTo([xml] $document) {
    <# The manifest with <longPathAware>true</longPathAware> added to its asm.v3 application/windowsSettings, keeping
       everything else it declares. #>
    $namespaces = New-Object System.Xml.XmlNamespaceManager($document.NameTable)
    $namespaces.AddNamespace('v3', $script:AsmV3Namespace)
    $namespaces.AddNamespace('ws', $script:LongPathAwareNamespace)
    $existing = $document.SelectSingleNode('//ws:longPathAware', $namespaces)
    if ($existing) { $existing.InnerText = 'true'; return $document }
    $application = $document.DocumentElement.SelectSingleNode('v3:application', $namespaces)
    if (-not $application) { $application = $document.DocumentElement.AppendChild($document.CreateElement('application', $script:AsmV3Namespace)) }
    $windowsSettings = $application.SelectSingleNode('v3:windowsSettings', $namespaces)
    if (-not $windowsSettings) { $windowsSettings = $application.AppendChild($document.CreateElement('windowsSettings', $script:AsmV3Namespace)) }
    $declaration = $document.CreateElement('longPathAware', $script:LongPathAwareNamespace)
    $declaration.InnerText = 'true'
    $windowsSettings.AppendChild($declaration) | Out-Null
    $document
}

function Get-PreferExternalManifest {
    $value = Get-ItemProperty -LiteralPath $script:SideBySideKey -Name PreferExternalManifest -ErrorAction SilentlyContinue
    if ($value) { $value.PreferExternalManifest } else { $null }
}

function Get-ProgramLongPathState([IO.FileInfo] $program) {
    $embedded = [NCrunchLongPathSupport.EmbeddedManifest]::Read($program.FullName)
    $embeddedDocument = if ($embedded) { ConvertFrom-ManifestBytes $embedded.Bytes } else { $null }
    $externalPath = "$($program.FullName).manifest"
    $externalDocument = if (Test-Path -LiteralPath $externalPath) { [xml] (Get-Content -LiteralPath $externalPath -Raw) } else { $null }
    $preferExternal = (Get-PreferExternalManifest) -eq 1
    $embeddedDeclares = Test-DeclaresLongPathAware $embeddedDocument
    $externalDeclares = Test-DeclaresLongPathAware $externalDocument
    # Windows applies the embedded manifest, and an external one only when the program has none embedded or
    # PreferExternalManifest is 1.
    $applied = if ($externalDocument -and ($preferExternal -or -not $embeddedDocument)) { $externalDeclares } else { $embeddedDeclares }
    [pscustomobject]@{
        Program            = $program.Name
        TargetFramework    = Get-TargetFramework $program.FullName
        EmbeddedDeclares   = $embeddedDeclares
        ExternalManifest   = if (-not $externalDocument) { 'none' } elseif ($externalDeclares) { 'declares' } else { 'does not declare' }
        LongPathAware      = $applied
        OriginalKept       = Test-Path -LiteralPath "$($program.FullName)$script:OriginalSuffix"
        Path               = $program.FullName
    }
}

function Test-IsElevated {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-CanWriteTo([string] $folder) {
    $probe = Join-Path $folder ([guid]::NewGuid().ToString('N') + '.probe')
    try { [IO.File]::WriteAllText($probe, ''); Remove-Item -LiteralPath $probe -Force; $true } catch { $false }
}

function Invoke-ThisScriptElevated([string] $scriptPath, [hashtable] $boundParameters) {
    <# Runs the script again in an elevated PowerShell, by a UAC prompt, waits for it, and shows what it printed. #>
    $log = Join-Path $env:TEMP ("NCrunchLongPathSupport-" + [guid]::NewGuid().ToString('N') + '.log')
    $arguments = New-Object System.Collections.Generic.List[string]
    foreach ($entry in $boundParameters.GetEnumerator()) {
        if ($entry.Value -is [switch] -or $entry.Value -is [bool]) { if ($entry.Value) { $arguments.Add("-$($entry.Key)") } }
        else { $arguments.Add("-$($entry.Key)"); $arguments.Add("'" + ((@($entry.Value) | ForEach-Object { "$_".Replace("'", "''") }) -join "','") + "'") }
    }
    $command = "& '$($scriptPath.Replace("'", "''"))' $($arguments -join ' ') *>&1 | Tee-Object -FilePath '$log'; exit `$LASTEXITCODE"
    $powerShell = (Get-Process -Id $PID).Path
    Write-Host "Asking Windows for an elevated PowerShell (a UAC prompt) to change files under $($boundParameters['Installation'])..."
    $process = Start-Process -FilePath $powerShell -Verb RunAs -Wait -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $command
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log; Remove-Item -LiteralPath $log -Force }
    if ($process.ExitCode -ne 0) { throw "The elevated run exited with $($process.ExitCode)." }
}

function Add-ChangeRecord([string] $recordFolder, [string] $installation, [string] $file, [string] $change, [string] $hashBefore, [string] $hashAfter, [string] $signatureBefore, [string] $signatureAfter) {
    if (-not (Test-Path -LiteralPath $recordFolder)) { New-Item -ItemType Directory -Path $recordFolder | Out-Null }
    [pscustomobject]@{
        Time            = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
        Installation    = $installation
        File            = $file
        Change          = $change
        Sha256Before    = $hashBefore
        Sha256After     = $hashAfter
        SignatureBefore = $signatureBefore
        SignatureAfter  = $signatureAfter
    } | Export-Csv -LiteralPath (Join-Path $recordFolder $script:RecordFileName) -Append -NoTypeInformation -Encoding UTF8
}

function Get-ChangeRecord([string] $recordFolder) {
    $file = Join-Path $recordFolder $script:RecordFileName
    if (Test-Path -LiteralPath $file) { @(Import-Csv -LiteralPath $file) } else { @() }
}

function Get-LastRecordedHashOf([string] $recordFolder, [string] $file) {
    <# The SHA-256 the file had after the last recorded change to it, or $null when none is recorded. #>
    $last = @(Get-ChangeRecord $recordFolder | Where-Object { $_.File -eq $file }) | Select-Object -Last 1
    if ($last) { $last.Sha256After } else { $null }
}

function Get-Sha256([string] $path) { if (Test-Path -LiteralPath $path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash } else { '' } }
function Get-SignatureStatus([string] $path) { if (Test-Path -LiteralPath $path) { "$((Get-AuthenticodeSignature -LiteralPath $path).Status)" } else { '' } }

Export-ModuleMember -Function * -Variable OriginalSuffix, ExternalManifestMarker, SideBySideKey, RecordFileName, WindowsRecordFolder
