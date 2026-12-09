# GRIDEm - GRIDE native on macOS

GRIDEm is the macOS member of the GRIDE line: an AppKit IDE for C90, C++11 and Shalimar on
macOS, Windows, Linux and the TMS320C6747, the equal of GRIDEd (GRIDE1's Windows IDE), built for
the Mac rather than translated from WinForms. It reads and writes the same files as GRIDEd -
`.pro`, `.grws`, `gride.settings.json`, `toolchain.json` - so a workspace moves between the two.

**The agreed reference is [`docs/GRIDEm-Design.md`](docs/GRIDEm-Design.md)**: C++14 only
(`-std=c++14 -pedantic -Werror`), in the plain style of its section 0a; the UI is Objective-C++
under the same rule. [`docs/PORTING.md`](docs/PORTING.md) holds the working rules every ported
file follows; [`docs/HANDOVER.md`](docs/HANDOVER.md) is the state of the work and what the first
build on the Mac has to do.

## Layout

```
Sources/Core       C++14   Json, StringUtil, PathUtil, LanguageTarget, TextFile
Sources/Platform   C++14   Paths, Environment, CommandLine, Process, Pty, JobGroup; FileWatch.mm (FSEvents)
Sources/Settings   C++14   ToolchainDefinitions, CompilerOptions, ToolchainSettings, GrideSettings (+ SettingsManager)
Sources/Model      C++14   BuildConfiguration, VsSolution, CcsReading, GrideProject, CcsProjectReader,
                           VsProjectReader, Workspace, XmlReader
Sources/Services   C++14   Block (the bridge to common/compile), RideToolchain, VisualStudio (Windows only), BuildMessage, MacroExpander, ToolRunner,
                           ToolVersions, ProgramRunner, CodeConverter, BuildEngine, ProjectTemplates,
                           Debugger, DebugProcess, GdbDebugger, ShalimarSession
Sources/UI         ObjC++  AppDelegate, Session, MainWindow (+File/+Edit/+Build/+Debug/+Commands), Commands,
                           Theme, Icons, HelpWindow, Welcome, Editor/, Panes/, Dialogs/
Resources                  Info.plist, toolchain.json (the Mac as host), share/ccs, docs, samples, Credits.rtf
Tests                      XCTest (Core, Platform, Settings, Model, Services, Parity) and Fixtures/
Tools                      GRIDEm-build, GRIDEm-plan, GRIDEm-toolcheck, build-toolchain.sh, make-xcodeproj.py, toolchain-diff.py
../common/compile  C++11   the block (GRIDEd's compile.dll): its portable sources are compiled into libGRIDEm.a
```

The C++ layers build into `build/libGRIDEm.a` with no AppKit in it; they compile and run on any
POSIX box. The class names follow GRIDEd's, one GRIDEd file to one `.h` + `.cpp`.

## Build

```
Tools/build-toolchain.sh   # the twelve tools for this Mac, from GRIDE1's toolchain/ (the parent folder, or ../GRIDE1), into build/toolchain
make                       # build/libGRIDEm.a and build/GRIDEm.app (the tools copied into it)
make run                   # build and open the app
make tools                 # build/GRIDEm-build (headless builds), build/GRIDEm-plan (what the block plans) and build/GRIDEm-toolcheck
make check                 # every C++ source compiled alone under the contract's flags
make xcodeproj             # GRIDEm.xcodeproj (libGRIDEm, GRIDEm, GRIDEmTests)
make test                  # the XCTest suite through xcodebuild
python3 Tools/toolchain-diff.py   # Resources/toolchain.json agrees with GRIDEd's, apart from the host
```

## Builds are planned by the block

Since 2026-12-10 GRIDEm builds a `.pro` as GRIDEd does: through the block, `common/compile`
(`common/Common_Compilation_Design.md`). Its portable sources are compiled into `libGRIDEm.a`
(`host.cpp`, Windows' machine, is left out); `Sources/Services/Block.cpp` gives it this Mac's
files and environment and turns its `\` paths into `/`. Build, Rebuild, Clean, Compile File,
Preprocess File (the `.pp` beside the objects, through `GRIDE_PREPROCESS_DIR`), Dry Run and Show
Build Log are the block's; GRIDEm's own planner still builds CCS and Visual Studio projects, a
lone file, Assemble Only, Link Only, a `.pro` of GRIDE's older form until it is saved, and any
target whose toolchain page is changed (`GRIDE_OLD_PLANNER=1` sends every build there). A group's
entries may be patterns (`"Sources": ["*.c"]`): the block expands them, and the model keeps the
entries apart from the files they give, as GRIDEd's does. A CCS 3.x project (`.pjt`) opens
read-only, read by the block.

What the Mac's `toolchain.json` says beyond GRIDEd's, because GRIDEd links no macOS program: the
host's linker role is `cxxLinker` (the C++ driver, which brings the C++ runtime) and
`shmrtDarwin` is the Shalimar runtime for arm64-darwin. `Tools/toolchain-diff.py` allows exactly
these host-only entries.

```
build/GRIDEm-plan <project.pro> [--config Debug|Release] [--target arm64-darwin] [--steps | --dry | --files]
build/GRIDEm-build <project.pro> --target macOS [--rebuild | --dry | --compile <file> | --preprocess <file>]
```

## Files GRIDEm uses

| File | Where |
|---|---|
| `toolchain.json` (shipped) | `GRIDEm.app/Contents/Resources` |
| `toolchain.json` (your overrides) | `~/Library/Application Support/GRIDE/` (portable: `toolchain.user.json` beside the app) |
| `gride.settings.json` | `~/Library/Application Support/GRIDE/` (portable: beside the app) |
| `*.pro`, `*.grws` | your projects, as GRIDEd writes them |
