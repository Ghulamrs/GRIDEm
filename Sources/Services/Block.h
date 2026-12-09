// =============================================================================
//  Block.h - GRIDEm's bridge to the block, common/compile (common/Common_Compilation_Design.md):
//  the one piece of code that turns a .pro, the settings and toolchain.json into a build's
//  commands, for every outlook. GRIDEd reaches it through compile.dll and clr/Block.cpp; GRIDEm
//  compiles the block's portable sources into libGRIDEm.a and gives it this machine's files and
//  environment through the two interfaces it asks for (Block.cpp's PosixFiles, PosixEnvironment).
//
//  The block writes its paths with '\' between folders, as on Windows: they are translated here
//  in both directions, so nothing outside this file sees one. A step's argument vector is joined
//  by the block's own windowsCommandLine, which ToolRunner reads back by the same rules.
// =============================================================================
#pragma once
#include <memory>
#include <string>
#include <vector>

namespace GRIDEm { namespace Services {

    class BlockStep
    {
    public:
        BlockStep() : Utf8(true), Wave(0) {}
        std::string Kind;                       // compile | assemble | link | archive
        std::string Tool;                       // toolchain.json's id
        std::string Program;
        std::vector<std::string> Argv;          // one element per argument, unquoted
        std::string CommandLine;                // the program and its arguments, quoted for ToolRunner
        std::string Directory;
        std::vector<std::string> Environment;   // "NAME=value", this step's own
        std::vector<std::string> Outputs;
        std::string Shown;
        std::string Source;                     // the file it reads first
        bool Utf8;
        int Wave;
    };

    class BlockProblem
    {
    public:
        std::string Severity;                   // error | warning | note
        std::string File;
        std::string Text;
    };

    enum class BlockAction { Build, Rebuild, Clean, CompileFile };

    struct BlockPlanData;

    // One planned build: its steps, its log and its stamps (made by Block::Plan)
    class BlockPlan
    {
    public:
        ~BlockPlan();
        BlockPlan(const BlockPlan&) = delete;
        BlockPlan& operator=(const BlockPlan&) = delete;

        std::vector<BlockStep> Steps;
        std::vector<BlockProblem> Problems;
        std::vector<std::string> Cleans;        // Clean and Rebuild: the folders to empty first
        std::vector<std::string> Notes;
        bool Runnable;
        bool AsksNative;
        std::string Program;                    // what the link writes, or ""
        std::string ObjectFolder, OutputFolder, LogFile;

        void WriteFiles();                      // the files the plan writes for a tool, and the folders
        std::vector<std::string> Begin();
        std::vector<std::string> Finished(int step, int exitCode, const std::string& output, double seconds);
        std::vector<std::string> UpToDate(int step);
        std::vector<std::string> End(double elapsedSeconds);
        std::string DryRun();
        std::string Planned();                  // the complete log before anything runs

        bool IsUpToDate(int step);
        void Ran(int step, bool succeeded);
        void SaveStamps();

    private:
        friend class Block;
        BlockPlan();
        std::unique_ptr<BlockPlanData> data;
    };
    typedef std::shared_ptr<BlockPlan> BlockPlanPtr;

    class BlockListed
    {
    public:
        BlockListed() : Pattern(false) {}
        std::string Group, Entry;
        bool Pattern;
        std::vector<std::string> Files;         // relative to the project, '/' between folders, in build order
    };

    // a project's groups as the outlook holds them, each with its entries as written (names and patterns)
    class BlockEntries
    {
    public:
        BlockEntries() : Changed(false) {}
        std::vector<std::string> Groups;
        std::vector<std::vector<std::string>> Entries;   // one list a group, in the groups' order
        std::vector<std::string> Exclude;
        bool Changed;
        std::string Note;
    };

    class Block
    {
    public:
        static std::string Version();           // "compile 1.10 - plans GRIDE's build commands"
        // `arch` is toolchain.json's; `settingsFile` the settings the build reads ("" for none);
        // `outlook` the head's last word ("GRIDEm 1.4")
        static BlockPlanPtr Plan(const std::string& project, const std::string& configuration, const std::string& arch,
                                 BlockAction action, const std::string& file, bool native,
                                 const std::string& workspaceFolder, bool showCommands, const std::string& outlook,
                                 const std::string& settingsFile);

        // a project's files by pattern (design 3.4)
        static std::vector<BlockListed> Files(const std::string& project);
        static std::vector<BlockListed> Files(const std::string& project, const BlockEntries& held);
        static BlockEntries WithFile(const std::string& project, const BlockEntries& held, const std::string& group, const std::string& file);
        static BlockEntries WithoutFile(const std::string& project, const BlockEntries& held, const std::string& file);
        static BlockEntries Renamed(const std::string& project, const BlockEntries& held, const std::string& from, const std::string& to);
        static BlockEntries AsPatterns(const std::string& project, const BlockEntries& held);
        // a .pro's text as it is, a CCS 3.x .pjt's as the .pro it means; false, with `problem` said, when unreadable
        static bool ProjectText(const std::string& project, std::string& text, std::vector<std::string>& notes, std::string& problem);

        // paths the block wrote ('\') as this machine writes them, and back
        static std::string Posix(const std::string& blockPath);
    };
}}
