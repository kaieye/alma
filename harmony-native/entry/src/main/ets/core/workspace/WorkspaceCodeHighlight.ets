/** The filename-to-language map and the Highlight.js-family token rules used
 * by both mobile source and Changes previews, expressed as ArkUI text runs. */
export class WorkspaceCodeSpan {
  text: string = '';
  color: string = '';
  strong: boolean = false;
  emphasis: boolean = false;

  constructor(text: string, color: string, strong: boolean = false, emphasis: boolean = false) {
    this.text = text;
    this.color = color;
    this.strong = strong;
    this.emphasis = emphasis;
  }
}

export class WorkspaceCodeLine {
  number: number = 0;
  parts: WorkspaceCodeSpan[] = [];

  constructor(number: number, parts: WorkspaceCodeSpan[]) {
    this.number = number;
    this.parts = parts;
  }
}

class WorkspaceCodeRange {
  start: number = 0;
  end: number = 0;
  scope: string = '';

  constructor(start: number, end: number, scope: string) {
    this.start = start;
    this.end = end;
    this.scope = scope;
  }
}

class WorkspaceMarkdownRule {
  readonly regex: RegExp;
  readonly scope: string;

  constructor(regex: RegExp, scope: string) {
    this.regex = regex;
    this.scope = scope;
  }
}

type WorkspaceRegexVisitor = (match: RegExpExecArray) => void;

/** Mobile's Xcode light / Atom One Dark code colours and file language map. */
export class WorkspaceCodeHighlighter {
  private static readonly light: Map<string, string> = new Map<string, string>([
    ['base', '#000000'], ['comment', '#006A00'], ['quote', '#006A00'], ['keyword', '#AA0D91'],
    ['literal', '#AA0D91'], ['name', '#000088'], ['variable', '#3F6E74'], ['string', '#C41A16'],
    ['code', '#C41A16'], ['link', '#0E0EFF'], ['title', '#1C00CF'], ['bullet', '#1C00CF'],
    ['number', '#1C00CF'], ['section', '#643820'], ['meta', '#643820'], ['type', '#5C2699'],
    ['builtin', '#5C2699'], ['attr', '#836C28'], ['addition', '#207843'], ['deletion', '#D64545']
  ]);
  private static readonly darkColors: Map<string, string> = new Map<string, string>([
    ['base', '#ABB2BF'], ['comment', '#5C6370'], ['quote', '#5C6370'], ['keyword', '#C678DD'],
    ['section', '#E06C75'], ['name', '#E06C75'], ['deletion', '#E06C75'], ['literal', '#56B6C2'],
    ['string', '#98C379'], ['addition', '#98C379'], ['attr', '#D19A66'], ['variable', '#D19A66'],
    ['number', '#D19A66'], ['type', '#D19A66'], ['bullet', '#61AEEE'], ['link', '#61AEEE'],
    ['meta', '#61AEEE'], ['title', '#61AEEE'], ['builtin', '#E6C07B'], ['code', '#98C379']
  ]);
  private static readonly keywordSets: Map<string, Set<string>> = new Map<string, Set<string>>([
    ['js', new Set('var let const function return if else for while do switch case default break continue new delete typeof instanceof in of class extends super this import export from as async await yield try catch finally throw static get set void with debugger interface type enum implements private protected public readonly declare namespace abstract keyof satisfies module'.split(' '))],
    ['swift', new Set('func let var if else guard return for in while repeat switch case default break continue fallthrough struct class enum protocol extension import init deinit self Self super static private fileprivate public internal open final override mutating throws throw rethrows try catch do defer async await actor some any where as is typealias associatedtype inout lazy weak unowned convenience required subscript operator nonisolated isolated sending consuming borrowing'.split(' '))],
    ['kotlin', new Set('fun val var if else when return for in while do class object interface enum sealed data inline value import package private public internal protected override open abstract final companion this super is as try catch finally throw suspend by get set init constructor typealias lateinit const operator infix reified out where break continue annotation vararg crossinline noinline'.split(' '))],
    ['java', new Set('public private protected static final class interface enum extends implements new return if else for while do switch case default break continue try catch finally throw throws import package this super void int long short byte char boolean float double abstract synchronized volatile transient native instanceof var record sealed permits yield'.split(' '))],
    ['go', new Set('func var const type struct interface map chan package import return if else for range switch case default break continue go defer select fallthrough goto'.split(' '))],
    ['rust', new Set('fn let mut const static struct enum trait impl for in while loop if else match return break continue use mod pub crate self Self super as where move ref type unsafe async await dyn extern'.split(' '))],
    ['c', new Set('auto break case char const continue default do double else enum extern float for goto if inline int long register return short signed sizeof static struct switch typedef union unsigned void volatile while class namespace template typename public private protected virtual override new delete this using try catch throw constexpr bool nullptr operator friend explicit noexcept static_cast dynamic_cast reinterpret_cast const_cast @interface @implementation @end @property self id'.split(' '))],
    ['cs', new Set('using namespace class struct interface enum public private protected internal static readonly const void int string bool var new return if else for foreach in while do switch case default break continue try catch finally throw async await override virtual abstract sealed this base get set record is as out ref'.split(' '))],
    ['php', new Set('function return if else elseif foreach for while do switch case default break continue class interface trait extends implements new public private protected static echo use namespace try catch finally throw fn match as require include const'.split(' '))],
    ['dart', new Set('void var final const class extends implements with mixin import return if else for in while do switch case default break continue new this super async await yield try catch finally throw late required static enum typedef get set'.split(' '))],
    ['python', new Set('def class return if elif else for in while break continue pass import from as with try except finally raise lambda yield global nonlocal assert del not and or is async await match case'.split(' '))],
    ['shell', new Set('if then else elif fi for in do done while until case esac function return select time local export readonly declare unset FROM RUN CMD COPY ADD ENV ARG WORKDIR EXPOSE ENTRYPOINT USER VOLUME LABEL'.split(' '))],
    ['ruby', new Set('def class module end if elsif else unless case when while until for in do begin rescue ensure raise return yield self super require require_relative include extend attr_accessor attr_reader attr_writer then and or not lambda proc'.split(' '))],
    ['sql', new Set('select from where insert into values update set delete create table drop alter add column index primary key foreign references join inner left right outer on as and or not null is in like group by order having limit offset distinct union all case when then else end default unique exists with returning begin commit rollback transaction view trigger if asc desc integer text real blob varchar int boolean'.split(' '))]
  ]);
  private static readonly literals: Set<string> = new Set('true false null nil None True False undefined NaN Infinity NULL YES NO iota'.split(' '));
  private static readonly builtins: Set<string> = new Set('console window document Math JSON Promise Object Array String Number Boolean Error Map Set require module process print len range str int float list dict set tuple open super isinstance enumerate zip map filter sorted type object println printf fmt make append cap panic recover copy close new echo cd ls cat grep sed awk rm mkdir cp mv curl git npm pnpm yarn node sudo source exit set read test chmod brew pip python go cargo docker kubectl ssh Int Double Float Bool Character Any Unit Long Void Optional Result Vec Option Box Some Ok Err usize isize u8 u16 u32 u64 i8 i16 i32 i64 f32 f64 str char byte rune error uint int64 int32 float64 string bool number boolean unknown never'.split(' '));
  private static readonly definitionWords: Set<string> = new Set('func fun fn def function class struct enum interface protocol trait type object extension impl module'.split(' '));
  private static readonly regexCache: Map<string, RegExp> = new Map<string, RegExp>();

  static language(path: string): string {
    const name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
    if (name === 'dockerfile' || name === 'containerfile') return 'dockerfile';
    if (name === 'makefile' || name === 'gnumakefile') return 'makefile';
    const dot = name.lastIndexOf('.');
    const ext = dot > 0 ? name.substring(dot + 1) : '';
    const map: Map<string, string> = new Map<string, string>([
      ['swift', 'swift'], ['ts', 'typescript'], ['tsx', 'typescript'], ['mts', 'typescript'], ['cts', 'typescript'],
      ['js', 'javascript'], ['jsx', 'javascript'], ['mjs', 'javascript'], ['cjs', 'javascript'], ['py', 'python'],
      ['rb', 'ruby'], ['go', 'go'], ['rs', 'rust'], ['java', 'java'], ['kt', 'kotlin'], ['kts', 'kotlin'],
      ['c', 'c'], ['h', 'c'], ['cc', 'cpp'], ['cpp', 'cpp'], ['cxx', 'cpp'], ['hpp', 'cpp'], ['hh', 'cpp'],
      ['m', 'objectivec'], ['mm', 'objectivec'], ['cs', 'csharp'], ['php', 'php'], ['sh', 'bash'], ['zsh', 'bash'],
      ['bash', 'bash'], ['fish', 'bash'], ['lua', 'lua'], ['sql', 'sql'], ['html', 'xml'], ['htm', 'xml'],
      ['xml', 'xml'], ['svg', 'xml'], ['plist', 'xml'], ['vue', 'xml'], ['svelte', 'xml'], ['css', 'css'],
      ['scss', 'scss'], ['less', 'less'], ['json', 'json'], ['jsonc', 'jsonc'], ['yaml', 'yaml'], ['yml', 'yaml'],
      ['toml', 'ini'], ['ini', 'ini'], ['cfg', 'ini'], ['md', 'markdown'], ['markdown', 'markdown'], ['mdx', 'markdown'],
      ['dart', 'dart'], ['scala', 'scala'], ['ex', 'elixir'], ['exs', 'elixir'], ['diff', 'diff'], ['patch', 'diff']
    ]);
    return map.get(ext) ?? '';
  }

  static lines(text: string, path: string, dark: boolean): WorkspaceCodeLine[] {
    const normalized = text.replace(/\r\n/g, '\n');
    const output: WorkspaceCodeLine[] = [];
    let current: WorkspaceCodeSpan[] = [];
    const all = WorkspaceCodeHighlighter.spans(normalized, WorkspaceCodeHighlighter.language(path), dark);
    for (const span of all) {
      const pieces = span.text.split('\n');
      for (let i = 0; i < pieces.length; i++) {
        if (pieces[i].length > 0) {
          current.push(new WorkspaceCodeSpan(pieces[i], span.color, span.strong, span.emphasis));
        }
        if (i + 1 < pieces.length) {
          output.push(new WorkspaceCodeLine(output.length + 1, current));
          current = [];
        }
      }
    }
    if (current.length > 0 || output.length === 0 || !normalized.endsWith('\n')) {
      output.push(new WorkspaceCodeLine(output.length + 1, current));
    }
    return output;
  }

  static spans(code: string, language: string, dark: boolean): WorkspaceCodeSpan[] {
    if (code.length === 0) return [];
    const palette = dark ? WorkspaceCodeHighlighter.darkColors : WorkspaceCodeHighlighter.light;
    // Android skips Highlightr above this size; keep large files responsive
    // and selectable while preserving the mobile plain-text fallback.
    if (code.length > 40000) return [new WorkspaceCodeSpan(code, palette.get('base') ?? '')];
    const colors: string[] = new Array<string>(code.length).fill(palette.get('base') ?? '');
    const strong: boolean[] = new Array<boolean>(code.length).fill(false);
    const emphasis: boolean[] = new Array<boolean>(code.length).fill(false);
    const ranges = WorkspaceCodeHighlighter.tokenize(code, language.toLowerCase().split(' ')[0].trim());
    for (const range of ranges) {
      const isStrong = range.scope === 'strong';
      const isEmphasis = range.scope === 'emphasis';
      const color = palette.get(range.scope) ?? ((isStrong || isEmphasis) ? palette.get('base') : undefined);
      if (color === undefined) continue;
      const start = Math.max(0, range.start);
      const end = Math.min(code.length, range.end);
      for (let i = start; i < end; i++) {
        colors[i] = color;
        if (isStrong) strong[i] = true;
        if (isEmphasis) emphasis[i] = true;
      }
    }
    const parts: WorkspaceCodeSpan[] = [];
    let start = 0;
    while (start < code.length) {
      let end = start + 1;
      while (end < code.length && colors[end] === colors[start] && strong[end] === strong[start] &&
        emphasis[end] === emphasis[start]) end++;
      parts.push(new WorkspaceCodeSpan(code.substring(start, end), colors[start], strong[start], emphasis[start]));
      start = end;
    }
    return parts;
  }

  private static tokenize(code: string, language: string): WorkspaceCodeRange[] {
    const family = WorkspaceCodeHighlighter.family(language);
    const out: WorkspaceCodeRange[] = [];
    if (family === 'plain') return out;
    if (family === 'markdown') WorkspaceCodeHighlighter.markdown(code, out);
    else if (family === 'diff') WorkspaceCodeHighlighter.diff(code, out);
    else if (family === 'markup') WorkspaceCodeHighlighter.markup(code, out);
    else WorkspaceCodeHighlighter.generic(code, language, family, out);
    return out;
  }

  private static family(language: string): string {
    if (['py', 'python', 'python3', 'gyp'].includes(language)) return 'python';
    if (['sh', 'bash', 'shell', 'zsh', 'console', 'shellsession', 'fish', 'dockerfile', 'docker', 'makefile', 'make', 'powershell', 'ps1'].includes(language)) return 'shell';
    if (['rb', 'ruby', 'gemspec', 'podspec', 'rake'].includes(language)) return 'ruby';
    if (['sql', 'pgsql', 'postgres', 'mysql', 'sqlite'].includes(language)) return 'sql';
    if (['json', 'jsonc', 'json5'].includes(language)) return 'json';
    if (['yaml', 'yml'].includes(language)) return 'yaml';
    if (['html', 'xml', 'svg', 'xhtml', 'plist', 'vue', 'svelte', 'jsx-html', 'xaml'].includes(language)) return 'markup';
    if (['css', 'scss', 'sass', 'less'].includes(language)) return 'css';
    if (['markdown', 'md', 'mdx'].includes(language)) return 'markdown';
    if (['diff', 'patch'].includes(language)) return 'diff';
    if (['toml', 'ini', 'cfg', 'conf', 'properties', 'editorconfig'].includes(language)) return 'toml';
    if (['text', 'txt', 'plaintext', 'plain', 'log'].includes(language)) return 'plain';
    return 'clike';
  }

  private static matches(code: string, regex: RegExp, visit: WorkspaceRegexVisitor): void {
    regex.lastIndex = 0;
    let match = regex.exec(code);
    while (match !== null) {
      visit(match);
      if (match[0].length === 0) regex.lastIndex++;
      match = regex.exec(code);
    }
  }

  private static add(out: WorkspaceCodeRange[], match: RegExpExecArray, scope: string, group: number = 0): void {
    const value = match[group];
    if (value === undefined || value.length === 0) return;
    const offset = group === 0 ? 0 : match[0].indexOf(value);
    out.push(new WorkspaceCodeRange(match.index + offset, match.index + offset + value.length, scope));
  }

  private static markdown(code: string, out: WorkspaceCodeRange[]): void {
    const taken: boolean[] = new Array<boolean>(code.length).fill(false);
    const rules: WorkspaceMarkdownRule[] = [
      new WorkspaceMarkdownRule(/^```[\s\S]*?^```/gm, 'code'),
      new WorkspaceMarkdownRule(/^#{1,6}[ \t].*$/gm, 'section'),
      new WorkspaceMarkdownRule(/^.+\n(=+|-+)[ \t]*$/gm, 'section'),
      new WorkspaceMarkdownRule(/^[ \t]*>.*$/gm, 'quote'),
      new WorkspaceMarkdownRule(/^[ \t]*([-*+]|\d+\.)(?=[ \t])/gm, 'bullet'),
      new WorkspaceMarkdownRule(/`[^`\n]+`/g, 'code'),
      new WorkspaceMarkdownRule(/\*\*[^*\n]+\*\*|__[^_\n]+__/g, 'strong'),
      new WorkspaceMarkdownRule(/(?<![*\w])\*[^*\n]+\*(?!\*)|(?<![_\w])_[^_\n]+_(?!_)/g, 'emphasis'),
      new WorkspaceMarkdownRule(/!?\[[^\]\n]*\]\([^\)\n]*\)/g, 'link')
    ];
    for (const rule of rules) {
      WorkspaceCodeHighlighter.matches(code, rule.regex, (match: RegExpExecArray) => {
        const start = match.index;
        const end = start + match[0].length;
        for (let i = start; i < end; i++) if (taken[i]) return;
        for (let i = start; i < end; i++) taken[i] = true;
        out.push(new WorkspaceCodeRange(start, end, rule.scope));
      });
    }
  }

  private static diff(code: string, out: WorkspaceCodeRange[]): void {
    let start = 0;
    for (const line of code.split('\n')) {
      const scope = line.startsWith('+++') || line.startsWith('---') || line.startsWith('diff ') || line.startsWith('index ')
        ? 'meta' : line.startsWith('@@') ? 'meta' : line.startsWith('+') || line.startsWith('>') ? 'addition'
          : line.startsWith('-') || line.startsWith('<') ? 'deletion' : '';
      if (scope.length > 0 && line.length > 0) out.push(new WorkspaceCodeRange(start, start + line.length, scope));
      start += line.length + 1;
    }
  }

  private static markup(code: string, out: WorkspaceCodeRange[]): void {
    const regex = /(<!--[\s\S]*?-->)|(<!\w[^>]*>)|(<\/?)((?:[\w:.-]+))((?:\s+[\w:.@-]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?)*)\s*(\/?>)?/g;
    const attrs = /([\w:.@-]+)(?:\s*=\s*("[^"]*"|'[^']*'|[^\s>]+))?/g;
    WorkspaceCodeHighlighter.matches(code, regex, (match: RegExpExecArray) => {
      if (match[1] !== undefined) WorkspaceCodeHighlighter.add(out, match, 'comment', 1);
      else if (match[2] !== undefined) WorkspaceCodeHighlighter.add(out, match, 'meta', 2);
      else {
        WorkspaceCodeHighlighter.add(out, match, 'name', 4);
        const attributes = match[5] ?? '';
        const base = match.index + (attributes.length > 0 ? match[0].indexOf(attributes) : 0);
        WorkspaceCodeHighlighter.matches(attributes, attrs, (attribute: RegExpExecArray) => {
          const name = attribute[1];
          const value = attribute[2];
          if (name !== undefined) {
            const at = base + attribute[0].indexOf(name);
            out.push(new WorkspaceCodeRange(at, at + name.length, 'attr'));
          }
          if (value !== undefined) {
            const at = base + attribute[0].indexOf(value);
            out.push(new WorkspaceCodeRange(at, at + value.length, 'string'));
          }
        });
      }
    });
  }

  private static generic(code: string, language: string, family: string, out: WorkspaceCodeRange[]): void {
    const cacheKey = `${family}:${language}`;
    let regex = WorkspaceCodeHighlighter.regexCache.get(cacheKey);
    if (regex === undefined) {
      const comment = family === 'python' || family === 'shell' || family === 'ruby' || family === 'yaml'
        ? '#[^\n]*' : family === 'toml' ? '[;#][^\n]*'
          : family === 'sql' ? '--[^\n]*|/\\*[\\s\\S]*?\\*/' : family === 'json' ? '//[^\n]*|/\\*[\\s\\S]*?\\*/'
            : family === 'css' ? '/\\*[\\s\\S]*?\\*/' : language === 'php' ? '//[^\n]*|#[^\n]*|/\\*[\\s\\S]*?\\*/'
              : '//[^\n]*|/\\*[\\s\\S]*?\\*/';
      let string = '"(?:\\\\.|[^"\\\\\\n])*"|\'(?:\\\\.|[^\'\\\\\\n])*\'';
      if (family === 'python') string = '"""[\\s\\S]*?"""|\'\'\'[\\s\\S]*?\'\'\'|[rbfuRBFU]{0,2}"(?:\\\\.|[^"\\\\\\n])*"|[rbfuRBFU]{0,2}\'(?:\\\\.|[^\'\\\\\\n])*\'';
      else if (family === 'shell' || family === 'ruby') string = '"(?:\\\\.|[^"\\\\])*"|\'[^\']*\'|`[^`]*`';
      else if (['swift', 'kotlin'].includes(language)) string = '"""[\\s\\S]*?"""|"(?:\\\\.|[^"\\\\\\n])*"|\'(?:\\\\.|[^\'\\\\\\n])*\'';
      else if (['javascript', 'typescript', 'jsx', 'tsx', 'mjs', 'cjs', 'go', 'rust'].includes(language)) string += '|`(?:\\\\.|[^`\\\\])*`';
      const variable = family === 'shell' || family === 'ruby' ? '(\\$\\{[^}\\n]*\\}|\\$[\\w@#?*!$-]+|@{1,2}\\w+)'
        : family === 'python' ? '(@[\\w.]+)' : family === 'css' ? '(@[\\w-]+|![\\w]+|\\$[\\w-]+)'
          : family === 'toml' ? '(^\\s*\\[[^\\]\\n]*\\])' : language === 'php' ? '(\\$\\w+)'
            : '(@\\w+|#\\s*(?:include|define|import|if|ifdef|ifndef|endif|else|pragma|elif|undef)\\b[^\\n]*)';
      const number = '(#[0-9a-fA-F]{3,8}\\b|\\b0[xX][0-9a-fA-F_]+\\b|\\b0[bB][01_]+\\b|\\b\\d[\\d_]*(?:\\.\\d+)?(?:[eE][+-]?\\d+)?[a-zA-Z%]*\\b)';
      regex = new RegExp(`(${comment})|(${string})|${number}|${variable}|([A-Za-z_][\\w$]*)`, 'gm');
      WorkspaceCodeHighlighter.regexCache.set(cacheKey, regex);
    }
    const keywords = ['json', 'yaml', 'toml', 'css'].includes(family)
      ? new Set<string>() : WorkspaceCodeHighlighter.keywordSet(language, family);
    let lastWord = '';
    WorkspaceCodeHighlighter.matches(code, regex, (match: RegExpExecArray) => {
      let group = 0;
      let scope = '';
      if (match[1] !== undefined) { group = 1; scope = 'comment'; }
      else if (match[2] !== undefined) {
        group = 2;
        const next = WorkspaceCodeHighlighter.nextNonSpace(code, match.index + match[0].length);
        scope = (family === 'json' || family === 'yaml') && next === ':' ? 'attr' : 'string';
      } else if (match[3] !== undefined) { group = 3; scope = 'number'; }
      else if (match[4] !== undefined) { group = 4; scope = family === 'toml' ? 'section' : family === 'shell' || family === 'ruby' || language === 'php' ? 'variable' : 'meta'; }
      else if (match[5] !== undefined) {
        group = 5;
        const word = match[5];
        const next = code[match.index + match[0].length];
        const after = WorkspaceCodeHighlighter.nextNonSpace(code, match.index + match[0].length);
        if (family === 'yaml' && (after === ':' || after === '=')) scope = 'attr';
        else if (family === 'toml') scope = after === '=' ? 'attr' : WorkspaceCodeHighlighter.literals.has(word) ? 'literal' : '';
        else if (family === 'css') scope = after === ':' ? 'attr' : '';
        else if (WorkspaceCodeHighlighter.literals.has(word)) scope = 'literal';
        else if ((family === 'sql' ? keywords.has(word.toLowerCase()) : keywords.has(word))) scope = 'keyword';
        else if (WorkspaceCodeHighlighter.definitionWords.has(lastWord)) scope = 'title';
        else if (WorkspaceCodeHighlighter.builtins.has(word)) scope = 'builtin';
        else if (family !== 'shell' && next !== '(' && word.length > 1 && word[0] === word[0].toUpperCase() && /[a-z]/.test(word)) scope = 'type';
        lastWord = word;
      }
      if (scope.length > 0) WorkspaceCodeHighlighter.add(out, match, scope, group);
      if (group !== 5) lastWord = '';
    });
  }

  private static nextNonSpace(code: string, from: number): string {
    for (let i = from; i < code.length; i++) if (code[i] !== ' ' && code[i] !== '\t') return code[i];
    return '';
  }

  private static keywordSet(language: string, family: string): Set<string> {
    if (family === 'python') return WorkspaceCodeHighlighter.keywordSets.get('python') ?? new Set<string>();
    if (family === 'shell') return WorkspaceCodeHighlighter.keywordSets.get('shell') ?? new Set<string>();
    if (family === 'ruby') return WorkspaceCodeHighlighter.keywordSets.get('ruby') ?? new Set<string>();
    if (family === 'sql') return WorkspaceCodeHighlighter.keywordSets.get('sql') ?? new Set<string>();
    if (['javascript', 'typescript', 'jsx', 'tsx', 'mjs', 'cjs', 'node'].includes(language)) {
      return WorkspaceCodeHighlighter.keywordSets.get('js') ?? new Set<string>();
    }
    if (language === 'swift') return WorkspaceCodeHighlighter.keywordSets.get('swift') ?? new Set<string>();
    if (['kotlin', 'kt', 'kts'].includes(language)) return WorkspaceCodeHighlighter.keywordSets.get('kotlin') ?? new Set<string>();
    if (['java', 'groovy', 'scala'].includes(language)) return WorkspaceCodeHighlighter.keywordSets.get('java') ?? new Set<string>();
    if (['go', 'golang'].includes(language)) return WorkspaceCodeHighlighter.keywordSets.get('go') ?? new Set<string>();
    if (['rust', 'rs'].includes(language)) return WorkspaceCodeHighlighter.keywordSets.get('rust') ?? new Set<string>();
    if (['c', 'h', 'cpp', 'c++', 'cc', 'hpp', 'cxx', 'objc', 'objective-c', 'objectivec', 'm', 'mm', 'zig'].includes(language)) {
      return WorkspaceCodeHighlighter.keywordSets.get('c') ?? new Set<string>();
    }
    if (['cs', 'csharp', 'c#'].includes(language)) return WorkspaceCodeHighlighter.keywordSets.get('cs') ?? new Set<string>();
    if (language === 'php') return WorkspaceCodeHighlighter.keywordSets.get('php') ?? new Set<string>();
    if (language === 'dart') return WorkspaceCodeHighlighter.keywordSets.get('dart') ?? new Set<string>();
    const all: Set<string> = new Set<string>();
    const families: string[] = ['js', 'swift', 'kotlin', 'go', 'rust', 'java'];
    for (const key of families) {
      const words = WorkspaceCodeHighlighter.keywordSets.get(key);
      if (words !== undefined) words.forEach((word: string) => all.add(word));
    }
    return all;
  }
}
