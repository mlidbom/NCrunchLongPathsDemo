# The changes to NCrunch's installations

What this repository's scripts change in an NCrunch installation to make it work with long paths: which programs,
by which command, what each change costs, and what an NCrunch update does to it. Measured on NCrunch 5.25.0.4.

## The change: one manifest entry per program

Every NCrunch program has an application manifest embedded in it, resource type `RT_MANIFEST` (24), id 1. In 5.25.0.4
it is the C# compiler's default manifest, which declares only `asInvoker`:

```xml
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity version="1.0.0.0" name="MyApplication.app"/>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v2">
    <security>
      <requestedPrivileges xmlns="urn:schemas-microsoft-com:asm.v3">
        <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
      </requestedPrivileges>
    </security>
  </trustInfo>
</assembly>
```

The change adds one element to it and keeps the rest:

```xml
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
    </windowsSettings>
  </application>
```

Windows honours it only where `HKLM\SYSTEM\CurrentControlSet\Control\FileSystem\LongPathsEnabled` is 1. Where it is 0,
the entry does nothing. .NET (Core) programs, such as Rider's `nCrunch.Rider.EngineHost.exe`, don't need it: their
runtime handles long paths itself.

For NCrunch's own build, this is an `app.manifest` holding the entry, given to each program's project with
`<ApplicationManifest>app.manifest</ApplicationManifest>`.

## Which programs need it

Measured by adding the entry one program at a time, until every row of the [README](README.md)'s table passed. A
program that ran undeclared in a passing run didn't need it.

| Installation | Program | Targets | Needed for | Without it |
|---|---|---|---|---|
| Console tool | `NCrunch.exe` | .NET Framework 4.0 | Every console run and every MCP session: it writes the source files into NCrunch's workspace | "could not be written to the workspace", `PathTooLongException` |
| Console tool | `nCrunch.BuildHost462.x64.exe` | .NET Framework 4.6.2 | Loading projects in Visual Studio's build environment (`/VS 2026`, the default when Visual Studio is installed) | "Could not find a part of the path '…\nCrunchTemp_<guid>.csproj'" |
| Grid node server | `NCrunch.GridNode.Service.exe` | .NET Framework 4.8 | Everything on the node: it writes the node's workspace | The node drops the work after a minute, with no error |
| Grid node server | `nCrunch.BuildHost462.x64.exe` | .NET Framework 4.6.2 | Building on the node | "NCrunch was unable to parse this project file … Could not find a part of the path 'C:\NGCW\…\obj\….csproj.nuget.g.targets'" |
| Visual Studio 2026 extension | *not yet measured* | | | |
| Rider 2026.3 plugin | *not yet measured* | | | |

Programs that took part undeclared, and coped: `NCrunch.MCP.exe`, `nCrunch.TaskRunner40.x64.exe`,
`nCrunch.TestHost48.x86.exe`, Visual Studio's `MSBuild.exe` (which declares the entry itself) and `dotnet.exe`. With the
dotnet build environment (`/VS dotnet`, the MCP server's default), `NCrunch.exe` alone was enough; the build host
didn't run.

NCrunch doesn't run the build host from the installation's folder. It copies it into
`%LOCALAPPDATA%\NCrunch\BuildSystem\<process id>\VS2026\` for each engine, and the copy carries the entry.

**Not measured:** 32-bit builds, which use `nCrunch.BuildHost462.x86.exe`, and other build environments, which may use
another `nCrunch.BuildHost<version>`. Declaring every build host covers them: `-Program 'nCrunch.BuildHost*.exe'`.

## The two ways to give a program the entry

### In the program itself (used for every result in the README)

`Add-NCrunchLongPathSupport.ps1` reads the embedded manifest and adds the entry. It writes the manifest back with
Windows' `BeginUpdateResource`/`UpdateResource`/`EndUpdateResource`, under the same id and language. Windows SDK's
`mt.exe` does the same:

```
mt.exe -inputresource:NCrunch.exe;#1 -out:NCrunch.exe.manifest
(add the element above to NCrunch.exe.manifest)
mt.exe -manifest NCrunch.exe.manifest -outputresource:NCrunch.exe;#1
```

What it costs:

- **The Authenticode signature.** It no longer matches, and Windows reports the program as not signed (`Valid` became
  `NotSigned`). A policy that allows only signed programs, such as App Control for Business or AppLocker with
  publisher rules, would block it (inferred, not tested).
- **The strong name.** `NCrunch.exe` and the build host are strong-named, and the change invalidates that too:
  `sn.exe -vf` reports "Strong name validation failed". They still load, because .NET Framework skips strong-name
  validation for full-trust programs by default. On a machine with
  `HKLM\SOFTWARE\Microsoft\.NETFramework\AllowStrongNameBypass` set to 0, they would be refused (inferred, not tested).
  The grid node's service isn't strong-named.
- **NCrunch's licence check passed** with every changed program.

### In a manifest file beside the program

`Add-NCrunchLongPathSupport.ps1 -Method External` leaves the program as it is. It writes `<program>.exe.manifest`
beside it, holding the program's own manifest with the entry added. Windows reads that file instead of the embedded
manifest only when `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\SideBySide\PreferExternalManifest` is 1, which
`-SetPreferExternalManifest` sets.

What it costs: the signature and the strong name stay valid, but `PreferExternalManifest` is machine-wide. While it
is 1, every program on the machine that has a `.manifest` file beside it runs with that file instead of its embedded
manifest.

*Not yet measured.*

## What the scripts write down

- **Each original** is kept beside its program, as `<program>.exe.original`.
- **Each change** goes into `NCrunchLongPathSupport.changes.csv` in the installation's folder: the time, the file, the
  change, its SHA-256 and signature status before and after. A change of `PreferExternalManifest` goes into the same
  file under `%ProgramData%\NCrunchLongPathSupport`, with the value it had.
- `Get-NCrunchLongPathSupport.ps1` lists, per installation, which programs declare the entry, where it comes from,
  and whether an original is kept.

## Undoing it

`Restore-NCrunchOriginals.ps1` moves every kept original back over its program and deletes the manifest files the
add script wrote. Once none of those files is left, it puts `PreferExternalManifest` back as it was, deleting it if it
was absent. Each step goes into the same records.

A program can't be changed or put back while it runs. First stop what runs from the installation: the grid node's
service (`Stop-Service NCrunchGridNode`), the IDE, or the MCP server's engine sessions.

## What an NCrunch update does

- **It takes the entry away.** The installer replaces the programs, so the add script must run again after each
  update. It notices that a kept original is from before the update, because the program's hash differs from the
  recorded one, and keeps the updated program as the original instead. The restore script deletes such a stale
  original rather than putting it back.
- **It leaves the scripts' files behind.** The installer doesn't know the `.original` and `.manifest` files or the
  record, so an update and an uninstall leave them in the folder. A `.manifest` file left behind would apply to the
  updated program, if `PreferExternalManifest` is 1 (inferred, not tested).
- **A repair of the installation** may put the original programs back (inferred, not tested).
