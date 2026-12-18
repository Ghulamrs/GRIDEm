// =============================================================================
//  MainWindow+Edit.mm - Edit, View, Window and Help menus; Find in Files
//  (GRIDEd's UI/MainForm.Edit.cpp)
//
//  Undo, the clipboard, Select All, Find and Replace in the document are the
//  Mac's own (the responder chain and the editor's Find bar, NSTextFinder);
//  Find in Files - GRIDEd's FindReplaceDialog in its third mode - is the sheet
//  below, with GRIDEd's scopes and its Find All / Replace All.
// =============================================================================
#import "MainWindow.h"
#import "Common.h"
#import "Commands.h"
#import "HelpWindow.h"
#import "Editor/SourceDocument.h"
#import "Editor/CodeView.h"
#import "Panes/PaneHost.h"
#import "Panes/FindResultsView.h"
#import "Panes/OutputView.h"
#import "Dialogs/DialogKit.h"
#import "Dialogs/Sheet.h"
#import "Dialogs/GoToLinePopover.h"
#import "Dialogs/WindowsSheet.h"
#include "../Core/StringUtil.h"
#include "../Core/TextFile.h"
#include "../Platform/Environment.h"
#include "../Platform/Paths.h"
#include <map>
#include <set>
#include <cstring>
#import "Editor/Gutter.h"
#import "Editor/Highlighter.h"
#import "Panes/BreakpointsNavigator.h"
#import "Panes/ClassNavigator.h"
#import "Panes/DisassemblyView.h"
#import "Panes/FilesNavigator.h"
#import "Panes/Inspector.h"
#import "Panes/IssuesView.h"
#import "Panes/MemoryView.h"
#import "Panes/RegistersView.h"
#import "Panes/StackView.h"
#import "Panes/TerminalView.h"
#import "Panes/VariablesView.h"
#import "Panes/WorkspaceNavigator.h"
#include <regex>

using namespace GRIDEm;

typedef NS_ENUM(NSInteger, GRFindScope) { GRFindCurrentDocument = 0, GRFindOpenDocuments, GRFindWorkspace };

// -----------------------------------------------------------------------------
//  the Find in Files sheet
// -----------------------------------------------------------------------------
@interface GRFindInFilesSheet : GRSheet
@property (nonatomic, readonly) NSString* pattern;
@property (nonatomic, readonly) NSString* replacement;
@property (nonatomic, readonly) GRFindScope scope;
@property (nonatomic, readonly) BOOL matchCase;
@property (nonatomic, readonly) BOOL wholeWord;
@property (nonatomic, readonly) BOOL useRegex;
@property (nonatomic, readonly) BOOL replaceAll;         // Replace All was pressed, not Find All
- (instancetype)initWithText:(NSString*)text;
@end

@implementation GRFindInFilesSheet
{
    NSTextField* _find;
    NSTextField* _replace;
    NSPopUpButton* _scope;
    NSButton* _case;
    NSButton* _word;
    NSButton* _regex;
}

- (instancetype)initWithText:(NSString*)text
{
    self = [super initWithTitle:@"Find in Files" size:NSMakeSize(520, 300)];
    if (self == nil) return nil;
    GRForm* form = [[GRForm alloc] init];
    _find = [form addText:@"Find what" value:GROr(text, @"")];
    _replace = [form addText:@"Replace with" value:@""];
    _scope = [form addPopup:@"Look in" items:@[ @"Current Document", @"All Open Documents", @"Entire Workspace" ]
                   selected:@"Entire Workspace"];
    _case = [form addCheck:@"Match case" on:NO];
    _word = [form addCheck:@"Match whole word" on:NO];
    _regex = [form addCheck:@"Use regular expressions (ECMAScript)" on:NO];
    [self setContentView:form.view];
    [self setOkTitle:@"Find All"];
    __weak GRFindInFilesSheet* weakSelf = self;
    [self addButton:@"Replace All" action:^{
        GRFindInFilesSheet* me = weakSelf;
        if (me == nil || me->_find.stringValue.length == 0) return;
        me->_replaceAll = YES;
        [me finish:YES];
    }];
    return self;
}

- (BOOL)accept
{
    if (_find.stringValue.length == 0) { [self showMessage:@"Type the text to find."]; return NO; }
    return YES;
}

- (NSString*)pattern { return _find.stringValue; }
- (NSString*)replacement { return _replace.stringValue; }
- (GRFindScope)scope { return (GRFindScope)MAX(0, _scope.indexOfSelectedItem); }
- (BOOL)matchCase { return _case.state == NSControlStateValueOn; }
- (BOOL)wholeWord { return _word.state == NSControlStateValueOn; }
- (BOOL)useRegex { return _regex.state == NSControlStateValueOn; }
@end

// the regular expression a search builds (GRIDEd's FindOptions::Build); false, with why, when it does not compile
static bool BuildRegex(const std::string& pattern, bool matchCase, bool wholeWord, bool useRegex, std::regex& out, std::string& why)
{
    std::string p;
    if (useRegex) p = pattern;
    else
        for (char c : pattern)
        {
            if (std::string("\\^$.|?*+()[]{}").find(c) != std::string::npos) p += '\\';
            p += c;
        }
    if (wholeWord) p = "\\b(?:" + p + ")\\b";
    try
    {
        std::regex::flag_type f = std::regex::ECMAScript;
        if (!matchCase) f |= std::regex::icase;
        out = std::regex(p, f);
    }
    catch (const std::regex_error& e) { why = std::string("not a regular expression: ") + e.what(); return false; }
    return true;
}

// -----------------------------------------------------------------------------
@implementation GRMainWindowController (Edit)

- (NSArray<NSString*>*)filesInScope:(GRFindScope)scope
{
    NSMutableArray<NSString*>* files = [NSMutableArray array];
    if (scope == GRFindCurrentDocument)
    {
        GRSourceDocument* d = self.editorArea.activeDocument;
        if (d.path != nil) [files addObject:d.path];
    }
    else if (scope == GRFindOpenDocuments)
    {
        for (GRSourceDocument* d in self.editorArea.documents) if (d.path != nil) [files addObject:d.path];
    }
    else if (self.session.workspace)
    {
        for (const Model::GrideProjectPtr& p : self.session.workspace->Projects)
            for (const std::string& f : p->AllFiles())
            {
                NSString* s = GRNS(f);
                if (Platform::Paths::IsFile(f) && ![files containsObject:s]) [files addObject:s];
            }
    }
    return files;
}

- (void)editFindInFiles
{
    GRCodeView* v = self.editorArea.activeCodeView;
    NSString* selected = v != nil ? [v.string substringWithRange:v.selectedRange] : @"";
    if ([selected rangeOfString:@"\n"].location != NSNotFound) selected = @"";
    GRFindInFilesSheet* sheet = [[GRFindInFilesSheet alloc] initWithText:selected];
    __weak GRMainWindowController* weakSelf = self;
    [sheet beginOn:self.window completion:^(BOOL ok) {
        GRMainWindowController* me = weakSelf;
        if (!ok || me == nil) return;
        std::regex re;
        std::string why;
        if (!BuildRegex(GRStd(sheet.pattern), sheet.matchCase, sheet.wholeWord, sheet.useRegex, re, why))
        {
            GRShowMessage(me.window, @"Find in Files", GRNS(why));
            return;
        }
        if (sheet.replaceAll) [me replaceAll:sheet regex:re];
        else [me findAll:sheet regex:re];
    }];
}

- (void)findAll:(GRFindInFilesSheet*)sheet regex:(const std::regex&)re
{
    NSArray<NSString*>* files = [self filesInScope:sheet.scope];
    [self.findResultsView begin:sheet.pattern];
    NSInteger withHits = 0;
    for (NSString* f in files)
    {
        GRSourceDocument* d = [self.editorArea documentForPath:f];
        std::string text;
        if (d != nil) text = GRStd(d.text);
        else
        {
            Core::FileEncoding enc;
            std::string error;
            if (!Core::TextFile::Read(GRStd(f), text, enc, error)) continue;
        }
        std::vector<std::string> lines = Core::StringUtil::SplitLines(text);
        BOOL hit = NO;
        for (size_t i = 0; i < lines.size(); i++)
            if (std::regex_search(lines[i], re))
            {
                [self.findResultsView addFile:f line:(NSInteger)i + 1 text:GRNS(lines[i])];
                hit = YES;
            }
        if (hit) withHits++;
    }
    [self.findResultsView end:withHits];
    [self showPane:@"FindResults"];
    [self setStatus:[NSString stringWithFormat:@"Searched %lu file(s).", (unsigned long)files.count]];
}

- (void)replaceAll:(GRFindInFilesSheet*)sheet regex:(const std::regex&)re
{
    NSArray<NSString*>* files = [self filesInScope:sheet.scope];
    std::string repl = GRStd(sheet.replacement);
    if (!sheet.useRegex) repl = Core::StringUtil::Replace(repl, "$", "$$");
    std::regex rx = re;          // the block may run after this method returned (the question below)
    void (^run)(void) = ^{
        int total = 0, changed = 0;
        for (NSString* f in files)
        {
            GRSourceDocument* d = [self.editorArea documentForPath:f];
            int n = 0;
            if (d != nil)
            {
                std::string text = GRStd(d.text);
                n = (int)std::distance(std::sregex_iterator(text.cbegin(), text.cend(), rx), std::sregex_iterator());
                if (n > 0)
                {
                    // through the editor, so Undo takes it back (GRIDEd's editor ReplaceAll)
                    NSString* now = GRNS(std::regex_replace(text, rx, repl));
                    GRCodeView* v = [self.editorArea codeViewsFor:d].firstObject;
                    NSRange all = NSMakeRange(0, d.textStorage.length);
                    if (v != nil && [v shouldChangeTextInRange:all replacementString:now])
                    {
                        [v.textStorage replaceCharactersInRange:all withString:now];
                        [v didChangeText];
                    }
                    else d.text = now;
                }
            }
            else
            {
                // written back in the file's own encoding (Windows-1252, UTF-16, BOM or not)
                std::string text, error;
                Core::FileEncoding enc;
                if (!Core::TextFile::Read(GRStd(f), text, enc, error))
                {
                    [self.outputView append:GRNS("Replace All: cannot read " + GRStd(f) + ": " + error) source:@"Tools"];
                    continue;
                }
                n = (int)std::distance(std::sregex_iterator(text.cbegin(), text.cend(), rx), std::sregex_iterator());
                if (n > 0 && !Core::TextFile::Write(GRStd(f), std::regex_replace(text, rx, repl), enc, error))
                {
                    [self.outputView append:GRNS("Replace All: cannot write " + GRStd(f) + ": " + error) source:@"Tools"];
                    n = 0;
                }
            }
            if (n > 0) { total += n; changed++; }
        }
        [self setStatus:[NSString stringWithFormat:@"%d occurrence(s) replaced in %d file(s).", total, changed]];
    };
    if (sheet.scope == GRFindWorkspace)
    {
        NSString* q = [NSString stringWithFormat:@"Replace in all %lu workspace file(s)? Files that are not open are changed on disk.",
                                                 (unsigned long)files.count];
        GRAskYesNo(self.window, @"Replace All", q, ^(BOOL yes) { if (yes) run(); });
        return;
    }
    run();
}

- (void)editGoToLine
{
    GRCodeView* v = self.editorArea.activeCodeView;
    if (v == nil) return;
    [GRGoToLinePopover showFrom:v current:[v currentLine] max:[v lineCount] done:^(NSInteger line) {
        if (line > 0) [v goToLine:line];
    }];
}

// an assembly file, whose names are C's with the convention's leading underscore (GRAsmCName)
static bool GRIsAssembly(NSString* path)
{
    NSString* ext = path.pathExtension.lowercaseString;
    return [ext isEqualToString:@"s"] || [ext isEqualToString:@"asm"] || [ext isEqualToString:@"sa"];
}

// An assembly file read once for what its labels mean: its `.asg` aliases (`_name` -> `name`), the names it exports
// (`.global`, `.globl`, `.def`, `PUBLIC`) and whether MASM's procs are its own (`OPTION PROC:PRIVATE`).
struct GRAsmFile { std::map<std::string, std::string> asg; std::set<std::string> exported; bool procPrivate = false; };

static std::string GRUpper(std::string s) { for (char& c : s) c = (char)toupper((unsigned char)c); return s; }

// a line of assembly with its comments blanked and its columns kept (common/SymbolScan.h's asmCode): `;`, `//` and
// `/* */` anywhere (`inBlock` carried from line to line), `*` in the first column, `#` first on the line or alone between
// blanks (` # note`; `#1` is an immediate); a string in double quotes stepped over
static std::string GRAsmCode(const std::string& line, bool& inBlock)
{
    std::string code = line;
    if (!inBlock && !line.empty() && line[0] == '*') return std::string(line.size(), ' ');
    bool lead = !inBlock;
    size_t i = 0;
    while (i < line.size())
    {
        if (inBlock)
        {
            size_t e = line.find("*/", i);
            size_t stop = e == std::string::npos ? line.size() : e + 2;
            for (size_t k = i; k < stop; k++) code[k] = ' ';
            if (e != std::string::npos) inBlock = false;
            i = stop;
            continue;
        }
        char c = line[i];
        if (c == '"')
        {
            size_t j = i + 1;
            while (j < line.size() && line[j] != '"') { if (line[j] == '\\') j++; j++; }
            i = j < line.size() ? j + 1 : line.size();
            lead = false;
            continue;
        }
        if (c == '/' && i + 1 < line.size() && line[i + 1] == '*') { inBlock = true; lead = false; continue; }
        bool blankAfter = i + 1 == line.size() || line[i + 1] == ' ' || line[i + 1] == '\t';
        bool hash = c == '#' && (lead || ((line[i - 1] == ' ' || line[i - 1] == '\t') && blankAfter));
        if (c == ';' || hash || (c == '/' && i + 1 < line.size() && line[i + 1] == '/'))
        {
            for (size_t k = i; k < line.size(); k++) code[k] = ' ';
            break;
        }
        if (c != ' ' && c != '\t') lead = false;
        i++;
    }
    return code;
}

// one line's words (GRAsmCode's, its comments blanked) with their columns, its strings left out, as asmWords reads it;
// bracketed: a word in `[ ]`, a TI predicate or an address
struct GRAsmWord { std::string text; size_t column; bool bracketed; };
static void GRAsmWords(const std::string& line, std::vector<GRAsmWord>& words, std::vector<std::string>& strings)
{
    words.clear();
    strings.clear();
    auto start = [](char c) { return isalpha((unsigned char)c) || c == '_' || c == '$'; };
    auto inside = [](char c) { return isalnum((unsigned char)c) || c == '_' || c == '$' || c == '.'; };
    int depth = 0;
    for (size_t i = 0; i < line.size(); )
    {
        char c = line[i];
        if (c == ';') break;
        if (c == '[') depth++;
        if (c == ']' && depth > 0) depth--;
        if (c == '"' || c == '\'')
        {
            size_t j = line.find(c, i + 1);
            if (j == std::string::npos) j = line.size();
            strings.push_back(line.substr(i + 1, j - i - 1));
            i = j + 1;
            continue;
        }
        if (start(c) || (c == '.' && i + 1 < line.size() && start(line[i + 1])))
        {
            size_t j = i + 1;
            while (j < line.size() && inside(line[j])) j++;
            words.push_back({ line.substr(i, j - i), i, depth > 0 });
            i = j;
            continue;
        }
        if (isdigit((unsigned char)c)) { while (i < line.size() && isalnum((unsigned char)line[i])) i++; continue; }
        i++;
    }
}

// a whole name, as a quoted `.asg` string may give one (`.asg "*+B15(4)", temp` names no C name)
static bool GRWholeName(const std::string& s)
{
    if (s.empty() || !(isalpha((unsigned char)s[0]) || s[0] == '_' || s[0] == '$')) return false;
    for (char c : s) if (!(isalnum((unsigned char)c) || c == '_' || c == '$')) return false;
    return true;
}

static GRAsmFile GRReadAsmFile(const std::vector<std::string>& lines)
{
    GRAsmFile a;
    std::vector<GRAsmWord> w;
    std::vector<std::string> strs;
    bool inBlock = false;
    for (const std::string& l : lines)
    {
        GRAsmWords(GRAsmCode(l, inBlock), w, strs);
        for (size_t k = 0; k < w.size(); k++)
        {
            std::string u = GRUpper(w[k].text);
            if (u == ".ASG")
            {
                if (k + 2 < w.size()) a.asg[w[k + 2].text] = w[k + 1].text;
                else if (k + 1 < w.size() && !strs.empty() && GRWholeName(strs[0])) a.asg[w[k + 1].text] = strs[0];
                break;
            }
            if (u == ".GLOBAL" || u == ".GLOBL" || u == ".DEF" || u == "PUBLIC")
            {
                for (size_t n = k + 1; n < w.size(); n++) a.exported.insert(w[n].text);
                break;
            }
            if (u == "OPTION" && k + 2 < w.size() && GRUpper(w[k + 1].text) == "PROC" && GRUpper(w[k + 2].text) == "PRIVATE")
            {
                a.procPrivate = true;
                break;
            }
        }
    }
    return a;
}

// **The C name an assembly name stands for** (the user, 2026-12-18), as common/SymbolScan.h's cNameOf reads it:
// the file's `.asg name, _name` first, then one leading `_` taken off; a C++ mangled `_Z...` keeps it.
static std::string GRAsmCName(const std::string& name, const GRAsmFile& file)
{
    auto a = file.asg.find(name);
    if (a != file.asg.end()) return a->second;
    if (name.size() > 1 && name[0] == '_' &&
        !(name.size() > 2 && name[1] == 'Z' && (isdigit((unsigned char)name[2]) || isupper((unsigned char)name[2]))))
        return name.substr(1);
    return name;
}

// the name a line of assembly (GRAsmCode's) defines, "" for none: a label followed by `:` or in the first column (TI's
// need no colon) by GRAsmColumnLabel's rule, MASM's `name PROC` or `name DD`, `.bss name, size`, `COMM x:DWORD`; not
// `NAME .set`, `NAME = 1`, a word in `[ ]` or a name with a `$`. proc: a PROC; common: `.comm`/`COMM`, which exports
static std::string GRAsmDefined(const std::string& line, const std::vector<GRAsmWord>& w, bool& proc, bool& common)
{
    proc = false;
    common = false;
    if (w.empty()) return "";
    std::string u0 = GRUpper(w[0].text), u1 = w.size() > 1 ? GRUpper(w[1].text) : "";
    if ((u0 == ".BSS" || u0 == ".LCOMM" || u0 == ".COMM" || u0 == "COMM" || u0 == "COMMON") && w.size() > 1)
    {
        common = u0 != ".BSS" && u0 != ".LCOMM";
        return w[1].text;
    }
    size_t after = w[0].column + w[0].text.size();
    while (after < line.size() && (line[after] == ' ' || line[after] == '\t')) after++;
    bool colon = after < line.size() && line[after] == ':';
    // a column-0 word with no `:` is a label unless a mnemonic with its operands after it (common/SymbolScan.h's
    // asmColumnLabel): `NOP`, `ret`, `push rbp` are none; `add` alone, or `add MVK ...` (label, then mnemonic), is one
    static const std::set<std::string> mnemonic = { "RET", "NOP", "IDLE", "PUSH", "POP", "CALL", "JMP", "MOV", "B", "BNOP",
        "CALLP", "ADD", "SUB", "LDW", "STW", "MVK", "MVKL", "MVKH", "END" };
    bool columnLabel = true;
    if (mnemonic.count(u0))
    {
        bool unit = u1.size() >= 3 && u1[0] == '.' && strchr("SLDM", u1[1]) != nullptr && (u1[2] == '1' || u1[2] == '2');
        if (after == line.size()) columnLabel = u0 != "RET" && u0 != "NOP" && u0 != "IDLE";
        else columnLabel = mnemonic.count(u1) || (!u1.empty() && u1[0] == '.' && !unit);
    }
    if (w[0].bracketed || w[0].text[0] == '.' || w[0].text.find('$') != std::string::npos ||
        (!colon && (w[0].column != 0 || !columnLabel)) || (after < line.size() && line[after] == '=')) return "";
    static const std::set<std::string> noLabel = { "PUBLIC", "EXTERN", "EXTRN", "EXTERNDEF", "END", "INCLUDE", "INCLUDELIB",
        "OPTION", "TITLE", "SUBTITLE", "ALIGN", "IF", "IFDEF", "IFNDEF", "ELSE", "ELSEIF", "ENDIF", "ASSUME", "COMMENT",
        "EVEN", "ORG", "PAGE", "COMM", "COMMON" };
    static const std::set<std::string> notDefining = { "SEGMENT", "ENDS", "ENDP", "EQU", "MACRO", "ENDM", "TEXTEQU",
        "STRUCT", "STRUC", "RECORD", "TYPEDEF", "PROTO", ".SET", ".EQU", ".EQUIV", ".ASG" };
    if (noLabel.count(u0) || notDefining.count(u1)) return "";
    proc = u1 == "PROC";
    return w[0].text;
}

// the word at the caret, found where it is defined in the workspace's sources: a function, a type, a macro, or an assembly
// label under its C name (`_main:` is C's `main`), another file's only where that file exports it; a match by the C name
// wins over one by the name as written, as the Windows editors' lookupName prefers it.
- (void)editJumpToDefinition
{
    GRCodeView* v = self.editorArea.activeCodeView;
    if (v == nil) return;
    NSString* s = v.string;
    NSRange sel = v.selectedRange;
    NSCharacterSet* ident = [NSCharacterSet characterSetWithCharactersInString:
                             @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
    NSUInteger b = sel.location, e = NSMaxRange(sel);
    while (b > 0 && [ident characterIsMember:[s characterAtIndex:b - 1]]) b--;
    while (e < s.length && [ident characterIsMember:[s characterAtIndex:e]]) e++;
    if (e <= b) { [self setStatus:@"Put the caret on a name to jump to its definition"]; return; }
    std::string raw = GRStd([s substringWithRange:NSMakeRange(b, e - b)]);
    std::string word = raw;
    GRSourceDocument* d = self.editorArea.activeDocument;
    const bool fromAssembly = d.path != nil && GRIsAssembly(d.path);
    if (fromAssembly) word = GRAsmCName(raw, GRReadAsmFile(Core::StringUtil::SplitLines(GRStd(s))));
    // every character a pattern gives a meaning taken literally, so a name the file's .asg gave is only a name
    auto quote = [](const std::string& n) {
        std::string q;
        for (char c : n) { if (strchr("\\^$.|?*+()[]{}", c) != nullptr) q += '\\'; q += c; }
        return q;
    };
    // in C and C++ the C name first, then the name as written where the two differ (a C name that is `_c_int00` itself)
    std::regex fn[2], macro[2], type[2];
    const int tiers = word == raw ? 1 : 2;
    try
    {
        for (int t = 0; t < tiers; t++)
        {
            std::string w = quote(t == 0 ? word : raw);
            fn[t] = std::regex("^[A-Za-z_][\\w\\s\\*&:<>,]*\\b" + w + "\\s*\\([^;]*$");
            macro[t] = std::regex("^\\s*#\\s*define\\s+" + w + "\\b");
            type[t] = std::regex("\\b(struct|class|union|enum|typedef)\\b[^;(]*\\b" + w + "\\b");
        }
    }
    catch (const std::regex_error&)
    {
        [self setStatus:[NSString stringWithFormat:@"Cannot search for %@: not a name", GRNS(word)]];
        return;
    }
    NSMutableArray<NSString*>* files = [[self filesInScope:GRFindWorkspace] mutableCopy];
    // from assembly its own file first, so its own `loop:` wins over another file's `loop` (as on Windows)
    if (d.path != nil && (fromAssembly || ![files containsObject:d.path]))
    {
        [files removeObject:d.path];
        [files insertObject:d.path atIndex:0];
    }
    std::vector<GRAsmWord> words;
    std::vector<std::string> strs;
    NSString* secondFile = nil;          // the first match by the name as written, taken where none by the C name is
    size_t secondLine = 0;
    try
    {
        for (NSString* f in files)
        {
            std::string text, error;
            Core::FileEncoding enc;
            GRSourceDocument* open = [self.editorArea documentForPath:f];
            if (open != nil) text = GRStd(open.text);
            else if (!Core::TextFile::Read(GRStd(f), text, enc, error)) continue;
            std::vector<std::string> lines = Core::StringUtil::SplitLines(text);
            const bool assembly = GRIsAssembly(f);
            GRAsmFile asmFile;
            if (assembly) asmFile = GRReadAsmFile(lines);
            const bool ownFile = d.path != nil && [f isEqualToString:d.path];
            bool inBlock = false;
            for (size_t i = 0; i < lines.size(); i++)
            {
                int tier = 0;                    // 1: by the C name, 2: by the name as written
                if (!assembly)
                {
                    for (int t = 0; t < tiers && tier == 0; t++)
                        if (std::regex_search(lines[i], macro[t]) || std::regex_search(lines[i], fn[t]) ||
                            std::regex_search(lines[i], type[t])) tier = t + 1;
                }
                else
                {
                    std::string code = GRAsmCode(lines[i], inBlock);
                    GRAsmWords(code, words, strs);
                    bool proc, common;
                    std::string name = GRAsmDefined(code, words, proc, common);
                    if (name.empty()) continue;
                    std::string c = GRAsmCName(name, asmFile);
                    if (c == word) tier = 1;
                    else if (name == raw || name == word) tier = 2;
                    else continue;
                    if (!(ownFile || common || asmFile.exported.count(name) || asmFile.exported.count(c) ||
                          (proc && !asmFile.procPrivate))) tier = 0;
                }
                if (tier == 1)
                {
                    [self openDocument:f line:(NSInteger)i + 1];
                    return;
                }
                if (tier == 2 && secondFile == nil) { secondFile = f; secondLine = i; }
            }
        }
    }
    catch (const std::regex_error&)
    {
        [self setStatus:[NSString stringWithFormat:@"Cannot search for %@: the search failed", GRNS(word)]];
        return;
    }
    if (secondFile != nil) { [self openDocument:secondFile line:(NSInteger)secondLine + 1]; return; }
    [self setStatus:[NSString stringWithFormat:@"No definition of %@ found in the workspace", GRNS(word)]];
}

// converts the indentation to the style chosen in Settings (tabs or spaces)
- (void)editTabify
{
    GRCodeView* v = self.editorArea.activeCodeView;
    if (v == nil) return;
    bool spaces = self.session.settings->Env->InsertSpaces;
    [v convertIndentation:!spaces];
    [self setStatus:spaces ? @"Indentation converted to spaces" : @"Indentation converted to tabs"];
}

// =============================================================================
//  View
// =============================================================================
- (void)viewZoom:(CGFloat)delta
{
    for (GRSourceDocument* d in self.editorArea.documents)
        for (GRCodeView* v in [self.editorArea codeViewsFor:d]) [v zoomBy:delta];
}

- (void)viewZoomReset
{
    CGFloat size = self.session.settings->Env->FontSize;
    for (GRSourceDocument* d in self.editorArea.documents)
        for (GRCodeView* v in [self.editorArea codeViewsFor:d]) [v resetZoom:size];
}

- (void)viewLineNumbers
{
    Settings::EnvironmentSettingsPtr env = self.session.settings->Env;
    env->LineNumbers = !env->LineNumbers;
    [self.editorArea applySettings];
}

- (void)viewWhitespace
{
    Settings::EnvironmentSettingsPtr env = self.session.settings->Env;
    env->ShowWhitespace = !env->ShowWhitespace;
    [self.editorArea applySettings];
}

- (void)viewStatusBar
{
    BOOL show = !self.statusBarShown;
    self.session.settings->Layout->StatusBar = show;
    [self setStatusBarVisible:show];
}

- (void)setThemeNamed:(NSString*)name
{
    self.session.settings->Env->Theme = GRStd(name);
    [self applyTheme];
    [self.session saveSettings];
}

// =============================================================================
//  Window
// =============================================================================
// floats the shown pane of the area that has the keyboard (the bottom area otherwise)
- (void)windowFloat
{
    GRPaneHost* host = self.bottomHost;
    NSResponder* r = self.window.firstResponder;
    if ([r isKindOfClass:[NSView class]])
        for (GRPaneHost* h in @[ self.navigatorHost, self.inspectorHost, self.debugHost, self.bottomHost ])
            if ([(NSView*)r isDescendantOf:h.view]) { host = h; break; }
    if (host.activePane != nil) [host floatPane:host.activePane.paneIdentifier];
}

- (void)windowDock
{
    for (GRPaneHost* h in @[ self.navigatorHost, self.inspectorHost, self.debugHost, self.bottomHost ]) [h dockAll];
}

// collapses (or brings back) every area round the editor
- (void)windowAutoHide
{
    self.autoHidden = !self.autoHidden;
    BOOL show = !self.autoHidden;
    [self setArea:self.sidebarItem shown:show];
    [self setArea:self.inspectorItem shown:show];
    [self setArea:self.bottomItem shown:show];
}

- (void)windowList
{
    NSMutableArray<NSString*>* titles = [NSMutableArray array];
    NSMutableArray<NSString*>* paths = [NSMutableArray array];
    NSArray<GRSourceDocument*>* docs = self.editorArea.documents;
    for (GRSourceDocument* d in docs)
    {
        [titles addObject:d.displayName];
        [paths addObject:GROr(d.path, @"")];
    }
    GRWindowsSheet* sheet = [[GRWindowsSheet alloc] initWithTitles:titles paths:paths];
    __weak GRMainWindowController* weakSelf = self;
    [sheet beginOn:self.window completion:^(BOOL ok) {
        GRMainWindowController* me = weakSelf;
        if (!ok || me == nil) return;
        NSMutableArray<GRSourceDocument*>* chosen = [NSMutableArray array];
        [sheet.selected enumerateIndexesUsingBlock:^(NSUInteger i, BOOL* stop) {
            (void)stop;
            if (i < docs.count) [chosen addObject:docs[i]];
        }];
        for (GRSourceDocument* d in chosen)
        {
            if (sheet.action == GRWindowsActivate) { [me.editorArea activateDocument:d]; break; }
            if (sheet.action == GRWindowsSave) [me.editorArea saveDocument:d];
            if (sheet.action == GRWindowsClose) [me.editorArea closeDocument:d done:^(BOOL closed) { (void)closed; }];
        }
    }];
}

// =============================================================================
//  Help
// =============================================================================
// where the help is looked for: the folder named in Settings, then the app's Resources/docs and
// Resources/help, then docs and help beside the program and above it (GRIDEd's HelpFolders)
- (NSArray<NSString*>*)helpFolders
{
    NSMutableArray<NSString*>* dirs = [NSMutableArray array];
    std::string named = Platform::Environment::Expand(self.session.settings->Env->HelpDirectory);
    if (!named.empty()) [dirs addObject:GRNS(Platform::Paths::ExpandHome(named))];
    std::string res = Platform::Paths::ResourcesDirectory();
    std::string app = Platform::Paths::AppDirectory();
    std::string above = Platform::Paths::DirectoryName(app);
    const std::string candidates[] = {
        Platform::Paths::Combine(res, "docs"), Platform::Paths::Combine(res, "help"), app,
        Platform::Paths::Combine(app, "docs"), Platform::Paths::Combine(app, "help"),
        Platform::Paths::Combine(above, "docs"), Platform::Paths::Combine(above, "help")
    };
    for (const std::string& d : candidates)
        if (![dirs containsObject:GRNS(d)]) [dirs addObject:GRNS(d)];
    return dirs;
}

- (NSString*)findHelpFile:(NSString*)baseName extensions:(NSArray<NSString*>*)extensions
{
    for (NSString* dir in [self helpFolders])
        for (NSString* ext in extensions)
        {
            NSString* f = [[dir stringByAppendingPathComponent:baseName] stringByAppendingPathExtension:ext];
            if ([[NSFileManager defaultManager] fileExistsAtPath:f]) return f;
        }
    return nil;
}

- (void)openHelpFile:(NSString*)baseName
{
    NSString* f = [self findHelpFile:baseName extensions:@[ @"html", @"htm", @"pdf", @"md", @"txt" ]];
    if (f != nil) { [[GRHelpWindow shared] showFile:f]; return; }
    NSString* text = [NSString stringWithFormat:@"The reference document is not installed yet.\n\nPlace %@.html (or .pdf / .md / .txt) "
                                                "in one of:\n%@\n\nThe first folder can be set in Settings > General.",
                                                baseName, [[self helpFolders] componentsJoinedByString:@"\n"]];
    GRShowMessage(self.window, @"Help", text);
}

- (void)helpReleaseNotes
{
    NSString* f = [self findHelpFile:@"ReleaseNotes" extensions:@[ @"txt", @"md" ]];
    NSString* text = f != nil ? [NSString stringWithContentsOfFile:f encoding:NSUTF8StringEncoding error:nil] : nil;
    if (text == nil)
        text = @"GRIDEm 1.5.0 - the Black outlook on the Mac\n"
                "===========================================\n\n"
                "* GRIDE native on macOS: AppKit, the Mac's menus, toolbar, Settings window and Dark Mode\n"
                "* Visual Studio's keys, or White's key set (Settings > Keyboard)\n"
                "* Workspaces (.grws) of GRIDE projects (.pro), CCS 7.4 / 5.5 projects and Visual Studio solutions\n"
                "* GRIDE's toolchain inside GRIDEm.app, as toolchain.json defines it: c90, cpp11 2.8, shalimar, c2s,\n"
                "  asm6x, lnk6x, sim6747, vm6747, with RTS6x and the Shalimar runtimes\n"
                "* Debugging: lldb on macOS, sim6747 and vm6747 on the C6747, a Shalimar program's own session;\n"
                "  F10 / F11 build and stop at main, and the program being debugged reads the Output pane's input line\n"
                "* F1: the Help the three outlooks (Black, Grey, White) share\n";
    GRTextSheet* sheet = [[GRTextSheet alloc] initWithTitle:@"Release Notes" text:text mono:YES];
    [sheet beginOn:self.window completion:^(BOOL ok) { (void)ok; }];
}
@end
