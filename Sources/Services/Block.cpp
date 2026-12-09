// =============================================================================
//  Block.cpp - see Block.h. The one file of GRIDEm that includes gride_compile.h: the block's
//  host on this machine (its files and environment, as common/compile/src/host.cpp is on
//  Windows) and the records it hands back, with every path written as this machine writes it.
// =============================================================================
#include "Block.h"
#include "../Platform/Paths.h"
#include "../Settings/ToolchainDefinitions.h"
#include "gride_compile.h"
#include <cstdlib>
#include <cstdio>
#include <dirent.h>
#include <sys/stat.h>

namespace GRIDEm { namespace Services {

    namespace bc = gride::compile;
    using Platform::Paths;

    namespace {

        std::string Slashed(const std::string& s)
        {
            std::string r = s;
            for (char& c : r) if (c == '\\') c = '/';
            return r;
        }

        std::vector<std::string> Slashed(const std::vector<std::string>& v)
        {
            std::vector<std::string> r;
            for (const std::string& s : v) r.push_back(Slashed(s));
            return r;
        }

        // the block's files on this machine: it hands '\' between folders and reads them back
        struct PosixFiles : bc::FileSystem
        {
            bool isFile(const std::string& path) override
            {
                struct stat st;
                return stat(Slashed(path).c_str(), &st) == 0 && S_ISREG(st.st_mode);
            }
            bool isDirectory(const std::string& path) override
            {
                struct stat st;
                return stat(Slashed(path).c_str(), &st) == 0 && S_ISDIR(st.st_mode);
            }
            bool read(const std::string& path, std::string& bytes) override
            {
                std::string error;
                return Paths::ReadFile(Slashed(path), bytes, error);
            }
            bool write(const std::string& path, const std::string& bytes) override
            {
                std::string p = Slashed(path), error;
                Paths::CreateDirectories(Paths::DirectoryName(p));
                // the build log is read by people: its paths as this machine writes them (the stamps,
                // which the block reads back, are kept as it wrote them)
                std::string ext = Paths::Extension(p);
                return Paths::WriteFile(p, ext == ".log" ? Slashed(bytes) : bytes, error);
            }
            long long modified(const std::string& path) override
            {
                struct stat st;
                if (stat(Slashed(path).c_str(), &st) != 0) return 0;
#if defined(__APPLE__)
                return static_cast<long long>(st.st_mtimespec.tv_sec) * 1000000000LL + st.st_mtimespec.tv_nsec;
#else
                return static_cast<long long>(st.st_mtim.tv_sec) * 1000000000LL + st.st_mtim.tv_nsec;
#endif
            }
            std::vector<std::string> list(const std::string& folder) override
            {
                std::vector<std::string> r;
                std::string dir = Slashed(folder);
                DIR* d = opendir(dir.c_str());
                if (d == nullptr) return r;
                while (dirent* e = readdir(d))
                {
                    std::string name = e->d_name;
                    if (name == "." || name == "..") continue;
                    r.push_back(isDirectory(dir + "/" + name) ? name + "\\" : name);
                }
                closedir(d);
                return r;
            }
        };

        // PATH is read by the block as Windows writes it, its folders between ';'
        struct PosixEnvironment : bc::Environment
        {
            std::string variable(const std::string& name) override
            {
                const char* v = std::getenv(name.c_str());
                if (v == nullptr) return std::string();
                std::string s = v;
                if (name == "PATH") for (char& c : s) if (c == ':') c = ';';
                return s;
            }
            std::string registry(const std::string&, const std::string&) override { return std::string(); }
        };

        PosixFiles& Files()
        {
            static PosixFiles* f = new PosixFiles();
            return *f;
        }

        PosixEnvironment& Env()
        {
            static PosixEnvironment* e = new PosixEnvironment();
            return *e;
        }

        bc::Paths PathsFor(const std::string& settingsFile)
        {
            bc::Paths p;
            p.programFolder = Paths::AppDirectory();
            // toolchain.json as GRIDEm finds it: $GRIDE_TOOLCHAIN, Contents/Resources, beside the program and above it
            p.shippedToolchain = Settings::ToolchainDefinitions::ShippedPath();
            std::string portable = Settings::ToolchainDefinitions::UserPath(true), user = Settings::ToolchainDefinitions::UserPath(false);
            if (Paths::IsFile(portable)) p.userToolchain = portable;
            else if (Paths::IsFile(user)) p.userToolchain = user;
            // the settings GRIDEm keeps (SettingsManager's: the portable file where there is one), as GRIDEd's
            // calls read %AppData%\\GRIDE\\settings.json - "Treat .c as .cpp" decides what *.cpp lists
            p.settings = settingsFile;
            if (p.settings.empty())
            {
                std::string portable = Paths::Combine(Settings::ToolchainDefinitions::PortableDirectory(), "settings.json");
                p.settings = Paths::IsFile(portable) ? portable : Paths::Combine(Paths::UserSettingsDirectory(), "settings.json");
            }
            // GRIDEm writes GRIDEd's (Black's) vocabulary of settings: environment.*
            p.outlook = "Black";
            return p;
        }

        bc::Workspace Loaded(const std::string& settingsFile)
        {
            return bc::Workspace::load(PathsFor(settingsFile), Files(), Env());
        }

        bc::ProjectEntries Held(const BlockEntries& held)
        {
            bc::ProjectEntries e;
            for (size_t g = 0; g < held.Groups.size(); ++g)
            {
                bc::FileGroup made;
                made.name = held.Groups[g];
                if (g < held.Entries.size()) made.entries = held.Entries[g];
                e.groups.push_back(made);
            }
            e.exclude = held.Exclude;
            return e;
        }

        BlockEntries Answer(const bc::EntriesChange& c)
        {
            BlockEntries r;
            for (const bc::FileGroup& g : c.entries.groups) { r.Groups.push_back(g.name); r.Entries.push_back(g.entries); }
            r.Exclude = c.entries.exclude;
            r.Changed = c.changed;
            r.Note = c.note;
            return r;
        }

        std::vector<BlockListed> Listed(const std::vector<bc::Listed>& listed)
        {
            std::vector<BlockListed> r;
            for (const bc::Listed& l : listed)
            {
                BlockListed b;
                b.Group = l.group; b.Entry = l.entry; b.Pattern = l.pattern; b.Files = l.files;
                r.push_back(b);
            }
            return r;
        }

        std::vector<std::string> Lines(const std::vector<std::string>& v) { return Slashed(v); }
    }

    struct BlockPlanData
    {
        BlockPlanData(const bc::Workspace& w, const bc::Request& r) : workspace(w), request(r) {}
        bc::Workspace workspace;
        bc::Request request;
        bc::Plan plan;
        std::unique_ptr<bc::BuildLog> log;
        std::unique_ptr<bc::Stamps> stamps;
    };

    BlockPlan::BlockPlan() : Runnable(false), AsksNative(false) {}
    BlockPlan::~BlockPlan() = default;

    std::string Block::Version() { return bc::version(); }
    std::string Block::Posix(const std::string& blockPath) { return Slashed(blockPath); }

    BlockPlanPtr Block::Plan(const std::string& project, const std::string& configuration, const std::string& arch,
                             BlockAction action, const std::string& file, bool native,
                             const std::string& workspaceFolder, bool showCommands, const std::string& outlook,
                             const std::string& settingsFile)
    {
        bc::Request request;
        request.project = project;
        request.configuration = configuration;
        request.target = arch;
        request.action = action == BlockAction::Rebuild ? bc::Rebuild : action == BlockAction::Clean ? bc::Clean
                       : action == BlockAction::CompileFile ? bc::CompileFile : bc::Build;
        request.file = file;
        request.native = native;
        request.workspaceFolder = workspaceFolder;

        BlockPlanPtr r(new BlockPlan());
        r->data.reset(new BlockPlanData(Loaded(settingsFile), request));
        BlockPlanData& d = *r->data;
        d.plan = d.workspace.plan(request);
        char when[32] = "";
        std::time_t now = std::time(nullptr);
        std::strftime(when, sizeof when, "%d-%m-%Y %H:%M:%S", std::localtime(&now));
        d.log.reset(new bc::BuildLog(d.workspace, request, d.plan, outlook, when));
        d.log->showCommands(showCommands);
        d.stamps.reset(new bc::Stamps(d.workspace, request, d.plan));

        for (const bc::Step& s : d.plan.steps)
        {
            BlockStep b;
            b.Kind = s.kind;
            b.Tool = s.tool;
            b.Program = Slashed(s.program);
            b.Argv = Slashed(s.argv);
            b.CommandLine = bc::windowsCommandLine(b.Program, b.Argv);
            b.Directory = Slashed(s.directory);
            for (const auto& v : s.environment) b.Environment.push_back(v.first + "=" + Slashed(v.second));
            b.Outputs = Slashed(s.outputs);
            b.Shown = s.shown;
            b.Source = s.inputs.empty() ? std::string() : Slashed(s.inputs[0]);
            b.Utf8 = s.encoding != "oem";
            b.Wave = s.wave;
            r->Steps.push_back(b);
        }
        for (const bc::Problem& p : d.plan.problems)
        {
            BlockProblem b;
            b.Severity = p.severity; b.File = Slashed(p.file); b.Text = p.text;
            r->Problems.push_back(b);
        }
        r->Cleans = Slashed(d.plan.cleans);
        r->Notes = d.plan.notes;
        r->Runnable = d.plan.runnable();
        r->AsksNative = d.plan.asksNative;
        r->Program = Slashed(d.plan.program);
        r->ObjectFolder = Slashed(d.plan.objectFolder);
        r->OutputFolder = Slashed(d.plan.outputFolder);
        r->LogFile = Slashed(d.log->file());
        return r;
    }

    void BlockPlan::WriteFiles()
    {
        // a folder that cannot be made: the first tool to write there says so
        if (!OutputFolder.empty()) Paths::CreateDirectories(OutputFolder);
        if (!ObjectFolder.empty()) Paths::CreateDirectories(ObjectFolder);
        for (const auto& f : data->plan.files) Files().write(f.first, f.second);
    }

    std::vector<std::string> BlockPlan::Begin() { return Lines(data->log->begin()); }
    std::vector<std::string> BlockPlan::Finished(int step, int exitCode, const std::string& output, double seconds)
    { return Lines(data->log->finished(step, exitCode, output, seconds)); }
    std::vector<std::string> BlockPlan::UpToDate(int step) { return Lines(data->log->upToDate(step)); }

    std::vector<std::string> BlockPlan::End(double elapsedSeconds)
    {
        return Lines(data->log->end(elapsedSeconds));
    }

    std::string BlockPlan::DryRun() { return Slashed(data->log->dryRun()); }
    std::string BlockPlan::Planned() { return Slashed(data->log->planned()); }

    bool BlockPlan::IsUpToDate(int step) { return data->stamps->upToDate(step); }
    void BlockPlan::Ran(int step, bool succeeded) { data->stamps->ran(step, succeeded); }
    void BlockPlan::SaveStamps() { data->stamps->save(); }

    std::vector<BlockListed> Block::Files(const std::string& project)
    {
        return Listed(Loaded(std::string()).files(project));
    }
    std::vector<BlockListed> Block::Files(const std::string& project, const BlockEntries& held)
    {
        return Listed(Loaded(std::string()).files(project, Held(held)));
    }
    BlockEntries Block::WithFile(const std::string& project, const BlockEntries& held, const std::string& group, const std::string& file)
    {
        return Answer(Loaded(std::string()).withFile(project, Held(held), group, file));
    }
    BlockEntries Block::WithoutFile(const std::string& project, const BlockEntries& held, const std::string& file)
    {
        return Answer(Loaded(std::string()).withoutFile(project, Held(held), file));
    }
    BlockEntries Block::Renamed(const std::string& project, const BlockEntries& held, const std::string& from, const std::string& to)
    {
        return Answer(Loaded(std::string()).renamed(project, Held(held), from, to));
    }
    BlockEntries Block::AsPatterns(const std::string& project, const BlockEntries& held)
    {
        return Answer(Loaded(std::string()).asPatterns(project, Held(held)));
    }

    bool Block::ProjectText(const std::string& project, std::string& text, std::vector<std::string>& notes, std::string& problem)
    {
        return bc::projectAsPro(project, text, notes, problem);
    }
}}

// The block's own functions that touch the machine (host.cpp's on Windows), defined for this one
namespace gride { namespace compile {

    FileSystem& systemFileSystem() { return GRIDEm::Services::Files(); }
    Environment& systemEnvironment() { return GRIDEm::Services::Env(); }

    Paths defaultPaths(const std::string& programFolder, const std::string& outlook)
    {
        Paths p = GRIDEm::Services::PathsFor(std::string());
        if (!programFolder.empty()) p.programFolder = programFolder;
        p.outlook = outlook;
        return p;
    }
}}
