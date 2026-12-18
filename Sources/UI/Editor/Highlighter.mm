// =============================================================================
//  Highlighter.mm - see Highlighter.h
// =============================================================================
#import "Highlighter.h"
#include <set>
#include <string>

using GRIDEm::Core::Language;

namespace {

    bool IsLetter(unichar c)
    {
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) return true;
        if (c < 0x80) return false;
        static NSCharacterSet* letters = [NSCharacterSet letterCharacterSet];
        return [letters characterIsMember:c];
    }
    bool IsDigit(unichar c) { return c >= '0' && c <= '9'; }
    bool IsLetterOrDigit(unichar c) { return IsDigit(c) || IsLetter(c); }

    std::string Lower(const std::string& s)
    {
        std::string r = s;
        for (char& c : r) if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
        return r;
    }

    // text[i...] starts with marker
    bool At(const unichar* text, NSUInteger length, NSUInteger i, NSString* marker)
    {
        NSUInteger n = marker.length;
        if (n == 0 || i + n > length) return false;
        for (NSUInteger k = 0; k < n; k++)
            if (text[i + k] != [marker characterAtIndex:k]) return false;
        return true;
    }

    NSUInteger Find(const unichar* text, NSUInteger length, NSString* marker, NSUInteger from)
    {
        NSUInteger n = marker.length;
        if (n == 0) return NSNotFound;
        for (NSUInteger i = from; i + n <= length; i++)
            if (At(text, length, i, marker)) return i;
        return NSNotFound;
    }

    NSUInteger FindChar(const unichar* text, NSUInteger length, unichar c, NSUInteger from)
    {
        for (NSUInteger i = from; i < length; i++)
            if (text[i] == c) return i;
        return NSNotFound;
    }

    // **The comments of a file GRIDE has no language for** (the user, 2026-12-18): the markers its kind of file
    // writes, by name - common/CommentMarkers.h's markersFor in Objective-C; change the two together.
    // lineFirst: the line markers only as a line's first word, in any case (a batch file's REM and ::).
    struct CommentMarkers { const char* line; const char* line2; const char* blockStart; const char* blockEnd; bool lineFirst; };
    CommentMarkers GRCommentMarkersFor(NSString* path)
    {
        // the text after the last '.', as markersFor takes it (pathExtension is "" for `.project` and `.cproject`)
        NSString* name = path.lastPathComponent.lowercaseString;
        NSRange dot = [name rangeOfString:@"." options:NSBackwardsSearch];
        NSString* ext = dot.location == NSNotFound ? @"" : [name substringFromIndex:dot.location + 1];
        auto is = ^BOOL(NSArray<NSString*>* list) { return [list containsObject:ext]; };
        if (is(@[ @"xml", @"html", @"htm", @"xaml", @"vcxproj", @"filters", @"props", @"targets", @"plist", @"svg", @"resx",
                  @"manifest", @"xsd", @"xsl", @"project", @"cproject", @"ccsproject" ]))
            return { "", "", "<!--", "-->", false };
        // the dotfiles that write `#`; another (CCS's .project and .cproject are XML) goes by its extension
        NSArray<NSString*>* hashDot = @[ @".gitignore", @".gitattributes", @".gitmodules", @".editorconfig", @".bashrc", @".zshrc",
                                         @".bash_profile", @".profile", @".env", @".npmrc", @".dockerignore", @".clang-format",
                                         @".clang-tidy" ];
        if ([name isEqualToString:@"makefile"] || [name isEqualToString:@"gnumakefile"] || [name isEqualToString:@"cmakelists.txt"] ||
            [hashDot containsObject:name] ||
            is(@[ @"mk", @"mak", @"sh", @"bash", @"zsh", @"py", @"cmake", @"yml", @"yaml", @"toml", @"conf",
                  @"properties", @"rb", @"pl", @"ps1", @"r", @"tcl", @"gitignore" ]))
            return { "#", "", "", "", false };
        if (is(@[ @"ini", @"inf", @"reg" ])) return { ";", "#", "", "", false };
        if (is(@[ @"def" ])) return { ";", "", "", "", false };
        if (is(@[ @"bat" ])) return { "REM", "::", "", "", true };
        if (is(@[ @"sql", @"lua", @"hs", @"vhd", @"vhdl", @"ada", @"adb", @"ads" ])) return { "--", "", "", "", false };
        if (is(@[ @"tex", @"m4" ])) return { "%", "", "", "", false };
        if (is(@[ @"pro", @"json", @"js", @"ts", @"java", @"cs", @"rc", @"idl", @"m", @"mm", @"swift", @"go", @"rs", @"kt",
                  @"glsl", @"hlsl", @"metal", @"vert", @"frag", @"css", @"scss", @"proto", @"gradle", @"dart", @"php", @"cmd",
                  @"ld", @"cfg", @"gel" ]))
            return { "//", "", "/*", "*/", false };
        return { "", "", "", "", false };
    }

    // a line marker at text[i], as common/CommentMarkers.h's lineMarkerAt: `#` only at a line's start or after a blank;
    // with lineFirst only as a command's first word (the line's, or after `&`, `&&`, `||`, `(`; past blanks and `@`),
    // in any case, a word marker ended by a blank
    bool MarkerAt(const unichar* text, NSUInteger length, NSUInteger i, NSString* marker, bool lineFirst)
    {
        NSUInteger n = marker.length;
        if (n == 0 || i + n > length) return false;
        if (!lineFirst)
        {
            if (!At(text, length, i, marker)) return false;
            return ![marker isEqualToString:@"#"] || i == 0 || text[i - 1] == ' ' || text[i - 1] == '\t' || text[i - 1] == '\n';
        }
        NSUInteger p = i;
        while (p > 0 && (text[p - 1] == ' ' || text[p - 1] == '\t' || text[p - 1] == '@')) p--;
        if (p > 0 && text[p - 1] != '\n' && text[p - 1] != '&' && text[p - 1] != '(' &&
            !(text[p - 1] == '|' && p > 1 && text[p - 2] == '|')) return false;
        for (NSUInteger k = 0; k < n; k++)
            if (tolower(text[i + k] < 128 ? text[i + k] : 0) != tolower([marker characterAtIndex:k])) return false;
        bool word = IsLetter([marker characterAtIndex:n - 1]);
        return !word || i + n == length || text[i + n] == ' ' || text[i + n] == '\t' || text[i + n] == '\r' || text[i + n] == '\n';
    }
}

@implementation GRHighlighter
{
    GRIDEm::Settings::LanguageSettingsPtr lang;
    std::set<std::string> keywords;
    std::set<std::string> types;
    bool caseInsensitive;
    bool dotIdents;
    NSString* lineComment;
    NSString* lineComment2;     // a second line comment: `#` beside `;` in an .ini, `//` greyed in C90
    BOOL commentsOnly;          // a file of no language: its comments greyed, nothing else
    bool quoted;                // in such a file whose line comment is `#` or `//`, a string in single quotes stepped over too
    bool lineFirst;             // in such a file, its line markers only as a command's first word (a batch file's REM)
    NSString* blockStart;
    NSString* blockEnd;
    __weak NSTextView* view;
    BOOL scheduled;
    NSFont* boldFont;           // the text font's bold face; nil where it has none of the same advance
}

- (instancetype)initWithLanguage:(GRIDEm::Settings::LanguageSettingsPtr)l
{
    self = [super init];
    if (self)
    {
        _theme = [[GRTheme current] resolvedFor:[NSApp effectiveAppearance]];
        [self setLanguage:l];
    }
    return self;
}

- (void)dealloc { [self detach]; }

- (void)setLanguage:(GRIDEm::Settings::LanguageSettingsPtr)l { [self setLanguage:l path:nil]; }

- (void)setLanguage:(GRIDEm::Settings::LanguageSettingsPtr)l path:(NSString*)path
{
    commentsOnly = NO;
    quoted = false;
    lineFirst = false;
    lineComment2 = @"";
    if (!l && path.length > 0)
    {
        CommentMarkers m = GRCommentMarkersFor(path);
        if (*m.line || *m.blockStart)
        {
            auto own = std::make_shared<GRIDEm::Settings::LanguageSettings>(Language::Other);
            own->Keywords.clear();
            own->Types.clear();
            own->LineComment = m.line;
            own->BlockCommentStart = m.blockStart;
            own->BlockCommentEnd = m.blockEnd;
            own->Preprocessor = false;
            l = own;
            commentsOnly = YES;
            lineFirst = m.lineFirst;
            quoted = strcmp(m.line, "#") == 0 || strcmp(m.line, "//") == 0;   // CommentMarkers.h's quotesSingle
            lineComment2 = [NSString stringWithUTF8String:m.line2];
        }
    }
    lang = l;
    keywords.clear();
    types.clear();
    caseInsensitive = l && (l->Lang == Language::Assembly || l->Lang == Language::LinkerCmd);
    dotIdents = caseInsensitive;
    if (l)
    {
        for (const std::string& k : l->Keywords) keywords.insert(caseInsensitive ? Lower(k) : k);
        for (const std::string& k : l->Types) types.insert(caseInsensitive ? Lower(k) : k);
        lineComment = [NSString stringWithUTF8String:l->LineComment.c_str()];
        blockStart = [NSString stringWithUTF8String:l->BlockCommentStart.c_str()];
        blockEnd = [NSString stringWithUTF8String:l->BlockCommentEnd.c_str()];
        // in assembly GNU's `/* */` whatever the settings say, as Black and Grey grey it
        if (l->Lang == Language::Assembly) { blockStart = @"/*"; blockEnd = @"*/"; }
        // C90 has no `//`, but a `//` there (a header shared with C++, a C99 habit) reads as a comment all the same
        if (l->Lang == Language::C90 && lineComment.length == 0) lineComment2 = @"//";
    }
    else
    {
        lineComment = @"";
        blockStart = @"";
        blockEnd = @"";
    }
    [self highlightVisible];
}

- (BOOL)isPlain { return !lang; }

// **Keywords bold** (the user, 2026-12-18: "Keywords should be bold"): the bold face of the editor's own font, and only
// where it keeps the font's advance - a column or the caret must not move. Menlo Bold is 7.225 pt to Menlo's 7.225 at 12
// pt, SF Mono's Semibold the same; a font with no bold face (Monaco) or a wider one keeps its keywords regular.
- (void)setTextFont:(NSFont*)font
{
    _textFont = font;
    boldFont = nil;
    if (font == nil) return;
    NSFont* b = [[NSFontManager sharedFontManager] convertFont:font toHaveTrait:NSBoldFontMask];
    if (b == nil || [b.fontName isEqualToString:font.fontName]) return;
    CGFloat w = [@"M" sizeWithAttributes:@{ NSFontAttributeName : font }].width;
    CGFloat bw = [@"M" sizeWithAttributes:@{ NSFontAttributeName : b }].width;
    CGFloat wi = [@"i" sizeWithAttributes:@{ NSFontAttributeName : font }].width;
    CGFloat bwi = [@"i" sizeWithAttributes:@{ NSFontAttributeName : b }].width;
    if (fabs(w - bw) < 0.01 && fabs(wi - bwi) < 0.01) boldFont = b;
    [self highlightVisible];
}

// ---- scanning ------------------------------------------------------------------

// a line comment opens at t[i]: the language's markers (a file of comments only by MarkerAt's rules); in an assembly
// file TI's `*` in the first column, `//` anywhere, and `#` first on its line or alone between blanks (` # note`; `#1`
// is an immediate) - common/SymbolScan.h's asmCode, Black's and Grey's the same
- (bool)lineCommentAt:(const unichar*)t length:(NSUInteger)length index:(NSUInteger)i
{
    if (commentsOnly)
        return MarkerAt(t, length, i, lineComment, lineFirst) || MarkerAt(t, length, i, lineComment2, lineFirst);
    if (lang && lang->Lang == Language::Assembly)
    {
        if (t[i] == '*' && (i == 0 || t[i - 1] == '\n')) return true;
        if (At(t, length, i, @"//")) return true;
        if (t[i] == '#')
        {
            NSUInteger k = i;
            while (k > 0 && (t[k - 1] == ' ' || t[k - 1] == '\t')) k--;
            if (k == 0 || t[k - 1] == '\n') return true;
            bool after = i + 1 == length || t[i + 1] == ' ' || t[i + 1] == '\t' || t[i + 1] == '\r' || t[i + 1] == '\n';
            if (k < i && after) return true;
        }
    }
    return (lineComment.length > 0 && At(t, length, i, lineComment)) || (lineComment2.length > 0 && At(t, length, i, lineComment2));
}

- (BOOL)inBlockComment:(NSString*)text from:(NSUInteger)from pos:(NSUInteger)pos
{
    if (!lang || blockStart.length == 0) return NO;
    NSUInteger length = text.length;
    std::vector<unichar> buf(length + 1);
    [text getCharacters:buf.data() range:NSMakeRange(0, length)];
    const unichar* t = buf.data();
    bool inBlock = false;
    NSUInteger i = from;
    NSUInteger n = MIN(pos, length);
    while (i < n)
    {
        if (inBlock)
        {
            NSUInteger e = Find(t, length, blockEnd, i);
            if (e == NSNotFound || e >= n) return YES;
            i = e + blockEnd.length;
            inBlock = false;
            continue;
        }
        unichar c = t[i];
        if (c == '"' || (c == '\'' && ((!dotIdents && !commentsOnly) || quoted)))   // skip a string literal, as tokenize does
        {
            NSUInteger j = i + 1;
            while (j < length && t[j] != c && t[j] != '\n') { if (t[j] == '\\') j++; j++; }
            i = j + 1;
            continue;
        }
        if ([self lineCommentAt:t length:length index:i])
        {
            NSUInteger e = FindChar(t, length, '\n', i);
            i = e == NSNotFound ? n : e + 1;
            continue;
        }
        if (At(t, length, i, blockStart)) { inBlock = true; i += blockStart.length; continue; }
        i++;
    }
    return inBlock ? YES : NO;
}

- (std::vector<GRToken>)tokenize:(NSString*)text start:(NSUInteger)start end:(NSUInteger)endIn
                  startInComment:(BOOL)startInComment
{
    std::vector<GRToken> r;
    if (!lang) return r;
    NSUInteger length = text.length;
    NSUInteger end = MIN(endIn, length);
    std::vector<unichar> buf(length + 1);
    [text getCharacters:buf.data() range:NSMakeRange(0, length)];
    const unichar* t = buf.data();
    bool hasBlock = blockStart.length > 0;
    NSUInteger i = start;

    if (startInComment && hasBlock)
    {
        NSUInteger e = Find(t, length, blockEnd, i);
        NSUInteger stop = e == NSNotFound ? end : MIN(end, e + blockEnd.length);
        r.push_back(GRToken{ i, stop - i, GRTokenComment });
        i = stop;
    }

    bool lineStart = i == 0 || t[i - 1] == '\n';
    while (i < end)
    {
        unichar c = t[i];
        if (c == '\n') { lineStart = true; i++; continue; }
        if (c == ' ' || c == '\t' || c == '\r') { i++; continue; }

        // block comment
        if (hasBlock && At(t, length, i, blockStart))
        {
            NSUInteger e = Find(t, length, blockEnd, i + blockStart.length);
            NSUInteger stop = e == NSNotFound ? end : MIN(end, e + blockEnd.length);
            r.push_back(GRToken{ i, stop - i, GRTokenComment });
            i = stop;
            lineStart = false;
            continue;
        }
        // line comment
        if ([self lineCommentAt:t length:length index:i])
        {
            NSUInteger e = FindChar(t, length, '\n', i);
            NSUInteger stop = (e == NSNotFound || e > end) ? end : e;
            r.push_back(GRToken{ i, stop - i, GRTokenComment });
            i = stop;
            continue;
        }
        // preprocessor directive at the start of a line: #include, #define ...
        if (lang->Preprocessor && c == '#' && lineStart)
        {
            NSUInteger j = i + 1;
            while (j < end && (t[j] == ' ' || t[j] == '\t')) j++;
            while (j < end && IsLetter(t[j])) j++;
            r.push_back(GRToken{ i, j - i, GRTokenPreprocessor });
            // <file.h> after #include
            NSUInteger k = j;
            while (k < end && t[k] == ' ') k++;
            if (k < end && t[k] == '<')
            {
                NSUInteger e = FindChar(t, length, '>', k);
                NSUInteger nl = FindChar(t, length, '\n', k);
                if (e != NSNotFound && (nl == NSNotFound || e < nl) && e < end)
                {
                    r.push_back(GRToken{ k, e - k + 1, GRTokenString });
                    j = e + 1;
                }
            }
            i = j;
            lineStart = false;
            continue;
        }
        lineStart = false;

        // string / char literal (in a file of comments only, stepped over uncoloured: `"http://x"` is no comment)
        if (c == '"' || (c == '\'' && ((!dotIdents && !commentsOnly) || quoted)))
        {
            NSUInteger j = i + 1;
            while (j < end && t[j] != c && t[j] != '\n') { if (t[j] == '\\') j++; j++; }
            if (j < end && t[j] == c) j++;
            if (j > end) j = end;
            if (!commentsOnly) r.push_back(GRToken{ i, j - i, GRTokenString });
            i = j;
            continue;
        }
        if (commentsOnly) { i++; continue; }
        // number: 42, 0x1F, 3.14f, 1e-3, 10UL
        if (IsDigit(c) || (c == '.' && i + 1 < end && IsDigit(t[i + 1])))
        {
            NSUInteger j = i + 1;
            while (j < end && (IsLetterOrDigit(t[j]) || t[j] == '.'
                               || ((t[j] == '+' || t[j] == '-') && (t[j - 1] == 'e' || t[j - 1] == 'E'))))
                j++;
            r.push_back(GRToken{ i, j - i, GRTokenNumber });
            i = j;
            continue;
        }
        // identifier / keyword
        if (IsLetter(c) || c == '_' || (dotIdents && (c == '.' || c == '-')))
        {
            NSUInteger j = i + 1;
            while (j < end && (IsLetterOrDigit(t[j]) || t[j] == '_' || (dotIdents && t[j] == '.'))) j++;
            NSString* w = [text substringWithRange:NSMakeRange(i, j - i)];
            std::string word = w.UTF8String ? w.UTF8String : "";
            if (caseInsensitive) word = Lower(word);
            if (keywords.count(word)) r.push_back(GRToken{ i, j - i, GRTokenKeyword });
            else if (types.count(word)) r.push_back(GRToken{ i, j - i, GRTokenType });
            else if (!dotIdents)
            {
                NSUInteger k = j;
                while (k < end && (t[k] == ' ' || t[k] == '\t')) k++;
                if (k < end && t[k] == '(') r.push_back(GRToken{ i, j - i, GRTokenFunction });
            }
            i = j;
            continue;
        }
        i++;
    }
    return r;
}

// ---- painting --------------------------------------------------------------------
- (void)attachToTextView:(NSTextView*)textView
{
    [self detach];
    view = textView;
    NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(textChanged:) name:NSTextStorageDidProcessEditingNotification
             object:textView.textStorage];
    NSClipView* clip = textView.enclosingScrollView.contentView;
    if (clip != nil)
    {
        clip.postsBoundsChangedNotifications = YES;
        [nc addObserver:self selector:@selector(scrolled:) name:NSViewBoundsDidChangeNotification object:clip];
    }
    [nc addObserver:self selector:@selector(themeChanged:) name:GRThemeDidChangeNotification object:nil];
    [self highlightVisible];
}

- (void)detach
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    view = nil;
}

- (void)textChanged:(NSNotification*)n
{
    NSTextStorage* storage = n.object;
    if (!(storage.editedMask & NSTextStorageEditedCharacters)) return;
    [self schedule];
}

- (void)scrolled:(NSNotification*)n { (void)n; [self schedule]; }

- (void)themeChanged:(NSNotification*)n
{
    (void)n;
    NSTextView* v = view;
    _theme = [[GRTheme current] resolvedFor:(v != nil ? v.effectiveAppearance : [NSApp effectiveAppearance])];
    [self schedule];
}

// one colouring per run of the main loop, however many edits came in it
- (void)schedule
{
    if (scheduled) return;
    scheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->scheduled = NO;
        [self highlightVisible];
    });
}

- (void)paintRange:(NSRange)range
{
    NSTextView* v = view;
    if (v == nil) return;
    NSLayoutManager* lm = v.layoutManager;
    NSString* text = v.string;
    if (lm == nil || range.length == 0 || NSMaxRange(range) > text.length) return;
    [lm removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:range];
    [lm addTemporaryAttribute:NSForegroundColorAttributeName value:self.theme.editorText forCharacterRange:range];
    if (!lang) return;
    // a block comment may have opened before the range: scan from far enough back
    NSUInteger from = 0;
    BOOL inComment = [self inBlockComment:text from:from pos:range.location];
    std::vector<GRToken> tokens = [self tokenize:text start:range.location end:NSMaxRange(range) startInComment:inComment];
    // the bold of a keyword is a font, which a temporary attribute cannot carry: it is set on the text itself, as an
    // attribute change alone - it enters no undo and marks nothing edited (textChanged reads only characters)
    NSTextStorage* ts = v.textStorage;
    // Only where the face differs: a scroll repaints the same range and changes nothing in the storage.
    BOOL bolding = boldFont != nil && _textFont != nil && ts != nil;
    std::vector<char> wantBold(bolding ? range.length : 0, 0);
    for (const GRToken& tk : tokens)
    {
        if (tk.length == 0) continue;
        NSRange r = NSIntersectionRange(NSMakeRange(tk.start, tk.length), range);
        if (r.length == 0) continue;
        [lm addTemporaryAttribute:NSForegroundColorAttributeName value:[self.theme colorForToken:tk.kind] forCharacterRange:r];
        if (bolding && tk.kind == GRTokenKeyword)
            for (NSUInteger k = r.location; k < NSMaxRange(r); k++) wantBold[k - range.location] = 1;
    }
    if (!bolding) return;
    BOOL editing = NO;
    for (NSUInteger k = 0; k < range.length; )
    {
        NSUInteger e = k + 1;
        while (e < range.length && wantBold[e] == wantBold[k]) e++;
        NSFont* want = wantBold[k] ? boldFont : _textFont;
        for (NSUInteger p = range.location + k; p < range.location + e; )
        {
            NSRange have;
            NSFont* f = [ts attribute:NSFontAttributeName atIndex:p longestEffectiveRange:&have
                              inRange:NSMakeRange(p, range.location + e - p)];
            NSUInteger stop = MIN(NSMaxRange(have), range.location + e);
            if (![f isEqual:want])
            {
                if (!editing) { [ts beginEditing]; editing = YES; }
                [ts addAttribute:NSFontAttributeName value:want range:NSMakeRange(p, stop - p)];
            }
            p = stop;
        }
        k = e;
    }
    if (editing) [ts endEditing];
}

- (void)highlightVisible
{
    NSTextView* v = view;
    if (v == nil || v.layoutManager == nil || v.textContainer == nil) return;
    NSRect visible = v.visibleRect;
    NSRange glyphs = [v.layoutManager glyphRangeForBoundingRect:visible inTextContainer:v.textContainer];
    NSRange chars = [v.layoutManager characterRangeForGlyphRange:glyphs actualGlyphRange:nullptr];
    // whole lines, so a token is never cut at the edge
    NSString* text = v.string;
    if (chars.location > text.length) return;
    if (NSMaxRange(chars) > text.length) chars.length = text.length - chars.location;
    chars = [text lineRangeForRange:chars];
    [self paintRange:chars];
}

- (void)highlightAll
{
    NSTextView* v = view;
    if (v == nil) return;
    [self paintRange:NSMakeRange(0, v.string.length)];
}
@end
