// =============================================================================
//  ProjectTemplates.h - starter files for File > New > Project and
//  Project > Add New Item. Content is plain text; edit freely.
//  (GRIDEd's Services/ProjectTemplates.h: ItemTemplate, ProjectTemplates)
// =============================================================================
#pragma once
#include "../Core/LanguageTarget.h"
#include "../Model/GrideProject.h"
#include <string>
#include <vector>

namespace GRIDEm { namespace Services {

    class ItemTemplate
    {
    public:
        ItemTemplate(const std::string& name, const std::string& ext, const std::string& folder)
            : Name(name), Extension(ext), Folder(folder) {}
        std::string Name;
        std::string Extension;
        std::string Folder;
        std::string ToString() const { return Name + "  (" + Extension + ")"; }
    };

    class ProjectTemplates
    {
    public:
        // template names shown in the New Project dialog, per language
        static std::vector<std::string> For(Core::Language l);
        static std::string Describe(const std::string& t);
        static std::vector<ItemTemplate> Items();
        // The groups a new project's files go into, by the layout asked for in New Project: the folders' own
        // names when the files are kept in src/ and inc/, the one format's Sources and Headers when they are
        // kept in the project's folder (as the examples are)
        static std::string SourceGroup(bool split) { return split ? "src" : "Sources"; }
        static std::string HeaderGroup(bool split) { return split ? "inc" : "Headers"; }
        static std::string LinkerGroup(bool split) { return split ? "linker" : "Linker"; }
        // Add New Item's group for a kind of file: the project's own group for that kind when it has one, under
        // either layout's name; else the name of the layout the project was made with
        static std::string GroupFor(const Model::GrideProjectPtr& p, const ItemTemplate& t);
        // the folder on disk a new file of a group goes into: where the group's first entry is ("src/*.c" ->
        // src/, "*.c" -> the project's folder); for a group with no entries, a folder of its name that is already
        // there; else the project's folder for the one format's names and the linker and doc groups, a folder of
        // the group's name for any other
        static std::string DirFor(const Model::GrideProjectPtr& p, const std::string& group);
        // Writes the starter files of a new project and adds them to it (GRIDEd's Populate). `split` keeps
        // sources in src/ and headers in inc/ (and a library's in lib/), else every file is in the project's
        // folder; with `split` a C or C++ project names inc in the .pro's "include". `header` writes <name>.h,
        // .h in C++ as in C, and includes it from the first source. A C6747 project, and only one, gets c6747.cmd.
        static void Populate(const Model::GrideProjectPtr& p, bool split, bool header);
        // starter content for Project > Add New Item
        static std::string ItemContent(const std::string& fileName, Core::Language projectLang);
        // the C6747 linker command file of a new project
        static std::string LinkerCmd();

    private:
        static void Write(const Model::GrideProjectPtr& p, const std::string& path, const std::string& content,
                          const std::string& folder);
        static std::string Guard(const std::string& name);
        static std::string Header(const std::string& name);
        static std::string MainSource(const Model::GrideProjectPtr& p, bool dsp, const std::string& header);
        static std::string LibrarySource(const std::string& name, const std::string& header);
        static std::string ShalimarStarter(const std::string& name, bool module);
        static void IncludeInc(const Model::GrideProjectPtr& p);
        static std::vector<std::string> Spellings(const std::string& folder);
    };
}}
