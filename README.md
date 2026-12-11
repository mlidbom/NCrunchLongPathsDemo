# NCrunch and paths longer than 259 characters

**The problem.** NCrunch 5.25 can't build or test a solution in which a file's whole path passes 259 characters, even
with Windows' `LongPathsEnabled` set. Windows lets a .NET Framework program past 259 characters only when the program's
application manifest declares `longPathAware`, and none of NCrunch's programs does. AI coding agents that work in git
worktrees nested under the repository make such paths routine.

**The fix asked of NCrunch's developer.** Add `<longPathAware>true</longPathAware>` to the application manifests of
NCrunch's .NET Framework programs. Measured here, four of them are enough for every way of running this solution
except Rider: `NCrunch.exe`, the build host (`nCrunch.BuildHost462.x64.exe`), the grid node's service
(`NCrunch.GridNode.Service.exe`), and Visual Studio's engine host (`nCrunch.EngineHost48.x64.exe`). Rider needs a
different fix, described below.

This repository shows it. It holds a small solution whose paths pass 259 characters wherever it is cloned, and scripts
that give NCrunch's installed programs the declaration and take it away again. It also holds the measurements of every
way of running NCrunch on it, before and after the change, on two machines. The exact changes are in
[CHANGES-TO-THE-NCRUNCH-INSTALLATIONS.md](CHANGES-TO-THE-NCRUNCH-INSTALLATIONS.md).

## Results

NCrunch 5.25.0.4 on Windows 11 with `LongPathsEnabled` set to 1, on a workstation and a build server, each with Visual
Studio 2026 Community, Rider 2026.3 and the .NET 11 SDK, and each running a grid node. "Before" is NCrunch as
installed; "after" has the declaration added to the programs in the last column. The solution has 11 tests, and
`dotnet test` passes all 11 on both machines.

| Way of running | Before | After | Programs that needed the declaration |
|---|---|---|---|
| Console tool | Build failure: `NCrunch.exe` can't write the source files into its workspace, and the build host can't load one project | 11 of 11 pass | `NCrunch.exe`; with Visual Studio's build environment (the default when Visual Studio is installed) also `nCrunch.BuildHost462.x64.exe` |
| Console tool, all work on a grid node | Nothing is built: the node drops the work after a minute without an error | 11 of 11 pass, all on the node | The client's two above; on the node, `NCrunch.GridNode.Service.exe` and `nCrunch.BuildHost462.x64.exe` |
| MCP server | 0 tests. `GetBuildErrors` reports the project that couldn't load, but not the failed build | 11 of 11 pass | As the console tool: each session runs `NCrunch.exe` |
| MCP server, all work on a grid node | 0 tests; the node drops the work without an error | 11 of 11 pass, all on the node | As the console tool with a grid node |
| Visual Studio 2026 | 0 tests: the engine host can't write `Greeter.cs` into the workspace | 11 of 11 pass | `nCrunch.EngineHost48.x64.exe` and `nCrunch.BuildHost462.x64.exe` in the extension's folder |
| Visual Studio 2026, all work on a grid node | 0 tests: the node's service can't store `Greeter.cs` in its snapshot folder, and the build host can't load one project | 11 of 11 pass, all on the node | The two above, and the node's two |
| Rider 2026.3 | 3 of 11 tests found; one project fails to compile. The files past 259 characters are left out | The same: no declaration helps | None: see below |
| Rider 2026.3, all work on a grid node | 0 tests: the node's service can't store `Greeter.cs` | 3 of 11 tests found, on the node; one project fails to compile | The node's two; Rider's own failure remains |
| Control: the same solution with short folder names | 11 of 11 pass, every way measured | 11 of 11 pass | none |

The workstation measured every row. The build server measured the console tool and MCP server rows, alone and on its
own grid node, before and after, with the same results; the workstation's runs also used the build server's node.
The build server's Visual Studio rows were measured after the change only, as the workstation had already shown
"before", and its Rider rows not at all. The measurements used the solutions in the `.sln` format. They have since
been converted to `.slnx`, and the console tool and MCP server rows run on them gave the same 11 of 11.

**Rider leaves out the long files, and no manifest can fix that.** In Rider, NCrunch's engine is
`nCrunch.Rider.EngineHost.exe`, which runs on .NET 8, where long paths work without the declaration. It wrote the
workspace without trouble, but it builds every project without the source files whose paths pass 259 characters, and
says nothing about them. So each test project shows 1 test instead of 3, and `Greetings.Tests.WithLongBuildOutputPaths`,
whose own short file uses the `Greeter` class from a long file, fails with "The name 'Greeter' does not exist in the
current context". Rider's own project model has the files: a ReSharper-based tool lists every one of them in the same
solution. So it is NCrunch's Rider integration that leaves them out.

**Warning: a grid node that can't do the work fails silently.** When the node hits the limit, it closes the connection
about a minute after it receives the work, and reports no error. When the client can't get through to the node at all,
nothing is logged either. Either way, if nothing else failed, the console tool reports `Result: OK` and exits with 0,
although no project was built and no test ran. Both were measured. The first was with the client declared and the
node not. The second was with the node given by a name that resolved to its IPv6 link-local address first: the TCP
connection opened, but NCrunch never got through, and logged nothing (the cause wasn't found). The same run, with the
node given by its IPv4 address, passed. A CI build that relies on the exit code passes in both cases.

**Where the platform itself stops.** `NetFrameworkAtLongOutputPaths.slnx` holds a .NET Framework 4.8 test project whose
compiled test assembly is at a path past 259 characters. NCrunch still fails on it with 82 of its programs declared,
every test, task and engine host among them: "The NCrunch task process was unexpectedly terminated". `dotnet test` doesn't run it
either. It reports "No test is available in …\Greetings.Tests.NetFrameworkLongOutput.dll" and exits with 0. It is kept
here to show that boundary: the declaration lets NCrunch go as far as the platform under it goes, and no further.

## What fails, exactly

On the unchanged console tool, from `RawResults.xml` (`<clone>` is the clone's folder, `…` the long folder names):

```
The file '<clone>\src\Greetings\…\Greeter.cs' could not be written to the workspace due to error:
System.IO.PathTooLongException: The specified path, file name, or both are too long. The fully qualified file name
must be less than 260 characters, and the directory name must be less than 248 characters.
   at nCrunch.Common.IO.DirectoryPath.EnsureExists()
   at nCrunch.Core.WorkspaceManagement.WorkspaceBuilder.writeMemberToDisk(SnapshotComponentMember member)
```

`NCrunch.exe` already carries `Switch.System.IO.UseLegacyPathHandling=false` and `Switch.System.IO.BlockLongPaths=false`
in its `.exe.config`, since 5.25. This exception is .NET Framework's text for the Win32 error that Windows returns
when a program without the manifest entry passes 259 characters.

The second failure is in the build host. To load a project, NCrunch writes a temporary copy of it beside the original,
`nCrunchTemp_<guid>.csproj`. That name is 8 characters longer than the project's own name here, so the copy's path
passes 259 while the project's own path doesn't:

```
System.IO.DirectoryNotFoundException: Could not find a part of the path
'<clone>\src\…\Greetings.Tests.WithLongBuildOutputPaths\nCrunchTemp_af9e6dcc-9a36-45cb-aa13-71a29b5b6eef.csproj'.
   at nCrunch.Common.IO.FilePath.<>c__DisplayClass39_0.<WriteContent>b__0()
   at nCrunch.VSIntegration2010.MSBuildIntegration.BuildableProject2010.Initialise(...)
   at nCrunch.Compiler.RemoteBuildRunner.AnalyseComponentBuild(ComponentLoadParameters parameters)
```

In Visual Studio, the same workspace failure comes from the engine host, `nCrunch.EngineHost48.x64.exe`, as a
`DirectoryNotFoundException` for the folder under the workspace base path.

A grid node fails before it builds anything. Its service can't store the solution's files in its snapshot folder:

```
System.IO.DirectoryNotFoundException: Could not find a part of the path 'C:\NCGS\3\src\Greetings\…'.
   at nCrunch.Common.IO.DirectoryPath.EnsureExists()
   at nCrunch.Core.Grid.Connectivity.ReceivableFileDataMessage.ReadData(BufferStream inboundData)
   at nCrunch.Core.Grid.Connectivity.GridMessageReceiver.TryRead(BufferStream inboundBuffer)
```

Visual Studio and Rider show this in the Distributed Processing window. The console tool and the MCP server report
nothing.

On a grid node with only its service declared, its build host fails the same way, writing into the node's workspace:
"NCrunch was unable to parse this project file because of an unexpected error: System.IO.DirectoryNotFoundException:
Could not find a part of the path 'C:\NGCW\…\obj\Greetings.Tests.WithLongBuildOutputPaths.csproj.nuget.g.targets'",
at `nCrunch.Compiler.RemoteBuildRunner.prepareProjectForBuild`.

With the declaration, MSBuild, the compiler and the test frameworks had no trouble. That includes xUnit, NUnit and a
.NET Framework 4.8 test project with a long source path, under both Visual Studio's build environment and `dotnet`.

## The solution

`NCrunchLongPathsDemo.slnx`: a class library and four test projects, 11 tests.

| Project | Target | Test framework | What is long |
|---|---|---|---|
| `Greetings` | netstandard2.0 | | one source file, 316 characters in a clone at `C:\Dev\NCrunchLongPathsDemo` |
| `Greetings.Tests.Xunit` | net10.0 | xUnit 2 | one source file, 333 characters |
| `Greetings.Tests.NUnit` | net10.0 | NUnit 4 | one source file, 333 characters |
| `Greetings.Tests.NetFramework` | net48 | xUnit 2 | one source file, 340 characters |
| `Greetings.Tests.WithLongBuildOutputPaths` | net10.0 | xUnit 2 | its folder is deep: the project file is under 260 characters, the files built into `obj` and `bin` pass 259 |

Four folders of 65 characters each make the source files long wherever the repository is cloned. The workspace that
NCrunch copies them into only makes them longer.

`NetFrameworkAtLongOutputPaths.slnx`: the library and one .NET Framework 4.8 test project whose build output passes
259 characters. It is kept apart because nothing runs its tests, as described above.

## Reproducing it

**What a machine needs**

- Windows 10 1607 or later, with long paths enabled, from an elevated prompt:
  `reg add HKLM\SYSTEM\CurrentControlSet\Control\FileSystem /v LongPathsEnabled /t REG_DWORD /d 1 /f`
- Git, cloning with long paths on, into a folder whose own path is 20 to 35 characters long. Shorter, and
  `Greetings.Tests.WithLongBuildOutputPaths`'s build output stays under 260; longer, and its project file passes 259:
  `git clone -c core.longpaths=true https://github.com/mlidbom/NCrunchLongPathsDemo.git C:\Dev\NCrunchLongPathsDemo`
- The .NET 10 SDK or later, and the .NET Framework 4.8 targeting pack (Visual Studio installs it).
- NCrunch 5.25: the console tool, the grid node server, the Visual Studio extension or the Rider plugin, as the row
  needs.
- PowerShell 7, or Windows PowerShell 5.1 with `-ExecutionPolicy Bypass`.

`dotnet test NCrunchLongPathsDemo.slnx` should pass 11 tests: the solution itself is sound.

**Each row**

| Row | How |
|---|---|
| Console tool | `.\measure\Invoke-NCrunchConsoleTool.ps1`. Add `-VisualStudioVersion dotnet` for the dotnet build environment. |
| Console tool, grid node | On the node's machine, elevated, export its connection invitation (since 5.25 a client needs it): `& "${env:ProgramFiles(x86)}\Remco Software\NCrunch Grid Node Server\NCrunch.GridNode.Configuration.exe" -ExportInvitation C:\Temp\node.invitation`. Then `.\measure\Invoke-NCrunchConsoleTool.ps1 -GridNodeInvitationFile C:\Temp\node.invitation`. If nothing is built and no error shows, the client may not be getting through to the node: the invitation holds the node's name, and `-GridNodeAddress <its IPv4 address>` connects where the name didn't here. |
| MCP server | `.\measure\Invoke-NCrunchMcpServer.ps1 -VisualStudioVersion 2026`. It starts an MCP server of its own on its own port and drives one engine session through it, as an agent does. |
| MCP server, grid node | `.\measure\Invoke-NCrunchMcpServer.ps1 -VisualStudioVersion 2026 -GridNodeInvitationFile C:\Temp\node.invitation` |
| Visual Studio, Rider | `.\measure\Set-SolutionGridNode.ps1` sets the solution's engine mode to run all tests automatically. Open `NCrunchLongPathsDemo.slnx`, enable NCrunch, and read the Tests window. |
| Visual Studio, Rider, grid node | Close the solution, then `.\measure\Set-SolutionGridNode.ps1 -GridNodeInvitationFile C:\Temp\node.invitation`. This sends all of the solution's work to the node, through the solution's own `.v3.ncrunchsolution.user`; NCrunch's global configuration is left alone. Open the solution again. `-Remove` undoes it. |
| Control | `.\measure\New-ShortPathCopy.ps1 -Destination C:\Temp\Short`, then any row with `-Solution C:\Temp\Short\NCrunchLongPathsDemo.slnx`. |

The console tool and MCP scripts print, per project, whether it loaded, built and passed, and where each test ran. They
also print which of NCrunch's programs took part, and use a configuration of their own, leaving yours alone.

**The change itself**

```powershell
.\scripts\Get-NCrunchLongPathSupport.ps1                     # which programs declare it, per installation; changes nothing
.\scripts\Add-NCrunchLongPathSupport.ps1 -Installation ConsoleTool -Program NCrunch.exe, nCrunch.BuildHost462.x64.exe
.\scripts\Restore-NCrunchOriginals.ps1                       # puts every original back
```

They need nothing beyond Windows and .NET. Each raises a UAC prompt when the installation's folder needs it. What they
change, and what that risks, is in [CHANGES-TO-THE-NCRUNCH-INSTALLATIONS.md](CHANGES-TO-THE-NCRUNCH-INSTALLATIONS.md).
