// =============================================================================
//  GRIDEm-plan.cpp - what the block (common/compile) plans for a .pro on this Mac, as GRIDEd's
//  gride-plan.exe prints it on Windows. It plans and runs nothing.
//
//    GRIDEm-plan <project.pro> [--config Debug|Release] [--target <arch>]
//                [--rebuild | --clean | --compile <file>] [--settings <file>] [--steps | --dry | --files]
//
//  With nothing more it prints the build log as it is planned. toolchain.json is the one GRIDEm
//  finds ($GRIDE_TOOLCHAIN, the bundle's Resources, beside the program); the tools are looked for
//  beside this program. The exit code is 0 when the plan is runnable.
// =============================================================================
#include "../Sources/Platform/Paths.h"
#include "../Sources/Services/Block.h"
#include <cstdio>
#include <cstring>
#include <string>

using namespace GRIDEm;
using namespace GRIDEm::Services;

int main(int argc, char** argv)
{
    std::string project, config = "Debug", target = "arm64-darwin", file, settings, show = "log";
    BlockAction action = BlockAction::Build;
    for (int i = 1; i < argc; i++)
    {
        std::string a = argv[i];
        auto next = [&]() { return i + 1 < argc ? std::string(argv[++i]) : std::string(); };
        if (a == "--config") config = next();
        else if (a == "--target") target = next();
        else if (a == "--rebuild") action = BlockAction::Rebuild;
        else if (a == "--clean") action = BlockAction::Clean;
        else if (a == "--compile") { action = BlockAction::CompileFile; file = Platform::Paths::FullPath(next()); }
        else if (a == "--settings") settings = Platform::Paths::FullPath(next());
        else if (a == "--steps") show = "steps";
        else if (a == "--dry") show = "dry";
        else if (a == "--files") show = "files";
        else if (project.empty() && !a.empty() && a[0] != '-') project = Platform::Paths::FullPath(a);
        else { std::fprintf(stderr, "GRIDEm-plan: unknown argument %s\n", a.c_str()); return 2; }
    }
    if (project.empty())
    {
        std::printf("usage: GRIDEm-plan <project.pro> [--config Debug|Release] [--target <arch>]\n"
                    "                   [--rebuild | --clean | --compile <file>] [--settings <file>] [--steps | --dry | --files]\n");
        return 2;
    }
    if (show == "files")
    {
        for (const BlockListed& l : Block::Files(project))
        {
            std::printf("%s\t%s\t%zu file(s)\n", l.Group.c_str(), l.Entry.c_str(), l.Files.size());
            for (const std::string& f : l.Files) std::printf("\t\t%s\n", f.c_str());
        }
        return 0;
    }
    BlockPlanPtr plan = Block::Plan(project, config, target, action, file, false, std::string(), true, "GRIDEm-plan", settings);
    if (show == "dry") std::fputs(plan->DryRun().c_str(), stdout);
    else if (show == "steps")
    {
        std::printf("program\t%s\nobjects\t%s\noutput\t%s\nlog\t%s\n", plan->Program.c_str(), plan->ObjectFolder.c_str(),
                    plan->OutputFolder.c_str(), plan->LogFile.c_str());
        for (const BlockProblem& p : plan->Problems) std::printf("%s\t%s\t%s\n", p.Severity.c_str(), p.File.c_str(), p.Text.c_str());
        for (const BlockStep& s : plan->Steps)
        {
            std::printf("%d\t%s\t%s\t%s\n", s.Wave, s.Kind.c_str(), s.Directory.c_str(), s.CommandLine.c_str());
            for (const std::string& e : s.Environment) std::printf("\t\tset %s\n", e.c_str());
        }
    }
    else std::fputs(plan->Planned().c_str(), stdout);
    return plan->Runnable ? 0 : 1;
}
