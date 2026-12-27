import 'package:code_forge/code_forge.dart';
import 'package:re_highlight/languages/all.dart';
import 'package:re_highlight/re_highlight.dart';
import 'additional_grammars/zig.dart';

final txt = Mode();
final unknown = Mode();

const String _cursorMarker = '__CURSOR__';

CustomCodeSnippet _snippet(String label, String template) {
  var value = template;
  final cursorLocations = <int>{};

  while (true) {
    final markerIndex = value.indexOf(_cursorMarker);
    if (markerIndex == -1) break;
    cursorLocations.add(markerIndex);
    value = value.replaceFirst(_cursorMarker, '');
  }

  if (cursorLocations.isEmpty) {
    cursorLocations.add(value.length);
  }

  return CustomCodeSnippet(
    label: label,
    value: value,
    cursorLocations: cursorLocations,
  );
}

bool _hasAnyExt(Set<String> exts, List<String> targets) {
  for (final target in targets) {
    if (exts.contains(target)) return true;
  }
  return false;
}

List<CustomCodeSnippet> _defaultSnippetsForExtensions(List<String> extensions) {
  final exts = extensions.map((e) => e.toLowerCase()).toSet();

  if (_hasAnyExt(exts, ['py', 'pyi'])) {
    return [
      _snippet('if', 'if condition:\n    __CURSOR__'),
      _snippet('if-else', 'if condition:\n    __CURSOR__\nelse:\n    __CURSOR__'),
      _snippet('while', 'while condition:\n    __CURSOR__'),
      _snippet('for', 'for item in items:\n    __CURSOR__'),
      _snippet('def', 'def function_name(params):\n    __CURSOR__'),
      _snippet('class', 'class ClassName:\n    def __init__(self):\n        __CURSOR__'),
    ];
  }

  if (_hasAnyExt(exts, ['js', 'jsx', 'mjs', 'cjs', 'ts', 'tsx'])) {
    return [
      _snippet('if', 'if (condition) {\n  __CURSOR__\n}'),
      _snippet('if-else', 'if (condition) {\n  __CURSOR__\n} else {\n  __CURSOR__\n}'),
      _snippet('while', 'while (condition) {\n  __CURSOR__\n}'),
      _snippet('for-of', 'for (const item of items) {\n  __CURSOR__\n}'),
      _snippet('function', 'function name(params) {\n  __CURSOR__\n}'),
      _snippet('try-catch', 'try {\n  __CURSOR__\n} catch (error) {\n  console.error(error);\n}'),
    ];
  }

  if (_hasAnyExt(exts, ['java', 'kt', 'kts', 'cs', 'swift', 'scala', 'groovy'])) {
    return [
      _snippet('if', 'if (condition) {\n  __CURSOR__\n}'),
      _snippet('if-else', 'if (condition) {\n  __CURSOR__\n} else {\n  __CURSOR__\n}'),
      _snippet('while', 'while (condition) {\n  __CURSOR__\n}'),
      _snippet('for', 'for (int i = 0; i < items.length; i++) {\n  __CURSOR__\n}'),
      _snippet('class', 'class ClassName {\n  __CURSOR__\n}'),
      _snippet('method', 'void methodName() {\n  __CURSOR__\n}'),
    ];
  }

  if (_hasAnyExt(exts, ['c', 'cpp', 'c++', 'cc', 'm', 'mm', 'rs', 'go', 'd'])) {
    return [
      _snippet('if', 'if (condition) {\n  __CURSOR__\n}'),
      _snippet('if-else', 'if (condition) {\n  __CURSOR__\n} else {\n  __CURSOR__\n}'),
      _snippet('for', 'for (int i = 0; i < count; i++) {\n  __CURSOR__\n}'),
      _snippet('while', 'while (condition) {\n  __CURSOR__\n}'),
      _snippet('function', 'void function_name() {\n  __CURSOR__\n}'),
    ];
  }

  if (_hasAnyExt(exts, ['sh', 'bash', 'zsh'])) {
    return [
      _snippet('if', 'if [[ condition ]]; then\n  __CURSOR__\nfi'),
      _snippet('if-else', 'if [[ condition ]]; then\n  __CURSOR__\nelse\n  __CURSOR__\nfi'),
      _snippet('while', 'while [[ condition ]]; do\n  __CURSOR__\ndone'),
      _snippet('for', 'for item in "\${1:-items}"; do\n  __CURSOR__\ndone'),
      _snippet('function', 'function name() {\n  __CURSOR__\n}'),
      _snippet('case', 'case "\$1" in\n  value)\n    __CURSOR__\n    ;;\n  *)\n    ;;\nesac'),
    ];
  }

  if (_hasAnyExt(exts, ['html', 'htm', 'xml'])) {
    return [
      _snippet('tag', '<tag>__CURSOR__</tag>'),
      _snippet('html5', '<!DOCTYPE html>\n<html lang="en">\n<head>\n  <meta charset="UTF-8" />\n  <meta name="viewport" content="width=device-width, initial-scale=1.0" />\n  <title>__CURSOR__</title>\n</head>\n<body>\n  __CURSOR__\n</body>\n</html>'),
      _snippet('div', '<div class="container">\n  __CURSOR__\n</div>'),
      _snippet('a', '<a href="__CURSOR__">link</a>'),
      _snippet('img', '<img src="__CURSOR__" alt="" />'),
    ];
  }

  if (_hasAnyExt(exts, ['css', 'scss', 'less'])) {
    return [
      _snippet('rule', '.selector {\n  __CURSOR__\n}'),
      _snippet('media', '@media (max-width: 768px) {\n  __CURSOR__\n}'),
      _snippet('flex-center', 'display: flex;\njustify-content: center;\nalign-items: center;\n__CURSOR__'),
      _snippet('variable', '--name: __CURSOR__;'),
      _snippet('keyframes', '@keyframes fade-in {\n  from { opacity: 0; }\n  to { opacity: 1; }\n}\n__CURSOR__'),
    ];
  }

  if (_hasAnyExt(exts, ['json'])) {
    return [
      _snippet('object', '{\n  "key": "__CURSOR__"\n}'),
      _snippet('array', '[\n  "__CURSOR__"\n]'),
      _snippet('kv', '"key": "__CURSOR__"'),
      _snippet('nested', '{\n  "name": "",\n  "meta": {\n    "__CURSOR__": ""\n  }\n}'),
      _snippet('config', '{\n  "enabled": true,\n  "timeout": 30,\n  "__CURSOR__": ""\n}'),
    ];
  }

  if (_hasAnyExt(exts, ['yaml', 'yml'])) {
    return [
      _snippet('key-value', 'key: __CURSOR__'),
      _snippet('list', 'items:\n  - __CURSOR__'),
      _snippet('nested', 'parent:\n  child: __CURSOR__'),
      _snippet('map', 'name: app\nversion: 1.0.0\n__CURSOR__: value'),
      _snippet('env', 'env:\n  KEY: __CURSOR__'),
    ];
  }

  if (_hasAnyExt(exts, ['md'])) {
    return [
      _snippet('h1', '# __CURSOR__'),
      _snippet('link', '[text](__CURSOR__)'),
      _snippet('code-block', '```\n__CURSOR__\n```'),
      _snippet('table', '| Column | Value |\n| --- | --- |\n| __CURSOR__ |  |'),
      _snippet('task-list', '- [ ] __CURSOR__'),
    ];
  }

  if (_hasAnyExt(exts, ['sql'])) {
    return [
      _snippet('select', 'SELECT __CURSOR__\nFROM table_name\nWHERE condition;'),
      _snippet('insert', 'INSERT INTO table_name (column1, column2)\nVALUES (__CURSOR__, value2);'),
      _snippet('update', 'UPDATE table_name\nSET column1 = __CURSOR__\nWHERE condition;'),
      _snippet('delete', 'DELETE FROM table_name\nWHERE __CURSOR__;'),
      _snippet('create-table', 'CREATE TABLE table_name (\n  id INTEGER PRIMARY KEY,\n  __CURSOR__ TEXT\n);'),
    ];
  }

  if (_hasAnyExt(exts, ['php', 'rb', 'lua', 'r', 'pl', 'jl', 'erl', 'ex', 'exs', 'fs', 'fsx', 'clj', 'cljs', 'hs'])) {
    return [
      _snippet('if', 'if (condition) {\n  __CURSOR__\n}'),
      _snippet('if-else', 'if (condition) {\n  __CURSOR__\n} else {\n  __CURSOR__\n}'),
      _snippet('while', 'while (condition) {\n  __CURSOR__\n}'),
      _snippet('function', 'function name(args) {\n  __CURSOR__\n}'),
      _snippet('loop', 'for (item in items) {\n  __CURSOR__\n}'),
      _snippet('log', 'print(__CURSOR__)'),
    ];
  }

  if (_hasAnyExt(exts, ['asm', 's'])) {
    return [
      _snippet('label', 'label:\n  __CURSOR__'),
      _snippet('function', '.global _start\n_start:\n  __CURSOR__'),
      _snippet('data', '.section .data\nmsg: .asciz "__CURSOR__"'),
      _snippet('text', '.section .text\n.global _start\n_start:\n  __CURSOR__'),
      _snippet('syscall', 'mov r7, #1\nmov r0, #0\nsvc #0\n__CURSOR__'),
    ];
  }

  return [
    _snippet('if', 'if (condition) {\n  __CURSOR__\n}'),
    _snippet('if-else', 'if (condition) {\n  __CURSOR__\n} else {\n  __CURSOR__\n}'),
    _snippet('while', 'while (condition) {\n  __CURSOR__\n}'),
    _snippet('loop', 'for (item in items) {\n  __CURSOR__\n}'),
    _snippet('function', 'function name() {\n  __CURSOR__\n}'),
    _snippet('comment', '// __CURSOR__'),
  ];
}

class LanguageSpec {
  final String name, details, helloWorld;
  final List<String> extensions, packages, binaries;
  final Mode? language;
  final String? command, installCommand;
  final List<CustomCodeSnippet>? customCodeSnippet;

  String? lspExecutable;
  List<String> args = []; 
  
  LanguageSpec({
    required this.name,
    required this.extensions,
    required this.details,
    required this.language,
    required this.helloWorld,
    this.command,
    this.installCommand,
    this.packages = const [],
    this.binaries = const [],
    List<CustomCodeSnippet>? customCodeSnippet,
  }) : customCodeSnippet = customCodeSnippet ?? _defaultSnippetsForExtensions(extensions);
}

final langtxt = LanguageSpec(
  name: 'Text File',
  extensions: ['txt'],
  details: 'A normal text file.',
  language: txt,
  helloWorld: 'Hello World',
);
final langpython = LanguageSpec(
  name: 'Python',
  extensions: ['py', 'pyi'],
  details: 'A popular language known for simplicity and versatility.',
  language: builtinAllLanguages['python'],
  helloWorld: 'print("Hello, World!")',
  packages: ['python3'],
  binaries: ['python3'],
  command: 'python3 {file}',
)..lspExecutable = 'ty' ..args = ['server'];
final langjavascript = LanguageSpec(
  name: 'Javascript',
  extensions: ['js', 'mjs', 'cjs'],
  details: 'A versatile scripting language for dynamic web development.',
  language: builtinAllLanguages['javascript'],
  helloWorld: 'console.log("Hello, World!");',
  packages: ['nodejs'],
  binaries: ['node'],
  command: 'node {file}',
);
final langjsx = LanguageSpec(
  name: 'JSX',
  extensions: ['jsx'],
  details: 'JavaScript with XML-like syntax for React components.',
  language: builtinAllLanguages['javascript'],
  helloWorld: 'const App = () => <h1>Hello, World!</h1>;',
);
final langtypescript = LanguageSpec(
  name: 'Typescript',
  extensions: ['ts'],
  details: 'A statically typed superset of JavaScript.',
  language: builtinAllLanguages['typescript'],
  helloWorld: 'console.log("Hello, World!");',
  packages: ['nodejs'],
  binaries: ['node'],
  command: 'node {file}',
);
final langtsx = LanguageSpec(
  name: 'TSX',
  extensions: ['tsx'],
  details: 'TypeScript with XML-like syntax for React components.',
  language: builtinAllLanguages['typescript'],
  helloWorld: 'const App = (): JSX.Element => <h1>Hello, World!</h1>;',
);
final langjava = LanguageSpec(
  name: 'Java',
  extensions: ['java'],
  details: 'A platform-independent language for enterprise and web apps.',
  language: builtinAllLanguages['java'],
  helloWorld:'public class tempCode{\n  public static void main(String[] args){ \n    System.out.println("Hello, World!");\n  }\n}',
  packages: ['openjdk21'],
  binaries: ['javac', 'java'],
  command: 'javac -d /tmp {file} && java -cp /tmp {class}',
);
final langc = LanguageSpec(
  name: 'C',
  extensions: ['c'],
  details:'A powerful, low-level language widely used in system programming.',
  language: builtinAllLanguages['c'],
  helloWorld:'#include <stdio.h> \n\nint main(){\n  printf("Hello, World!");\n  return 0;\n}',
  packages: ['gcc'],
  binaries: ['gcc'],
  command: 'gcc {file} -o {out} && {out}',
)..lspExecutable = 'clangd' ..args = const [];

final langH = LanguageSpec(
  name: 'C/C++ header file',
  extensions: ['h', 'hpp'],
  details: "C/C++ header file",
  language: builtinAllLanguages['c'],
  helloWorld: "",
);

final langcpp = LanguageSpec(
  name: 'C++',
  extensions: ['cpp','c++','cc'],
  details:'A high-performance language used for system programming and games.',
  language: builtinAllLanguages['cpp'],
  helloWorld:'#include <iostream> \n\nint main(){\n  std::cout << "Hello, World!" << std::endl;\n  return 0; }',
  packages: ['g++'],
  binaries: ['g++'],
  command: 'g++ {file} -o {out} && {out}',
);

final langdart = LanguageSpec(
  name: 'Dart',
  extensions: ['dart'],
  details:'Optimized for building fast, multi-platform apps, often with Flutter.',
  language: builtinAllLanguages['dart'],
  helloWorld: 'void main(){\n print("Hello, World!");\n}',
  command: 'dart',
  customCodeSnippet: [
    CustomCodeSnippet(
      label: 'if',
      value: 'if (condition) {\n  \n}',
      cursorLocations: {4},
    ),

    CustomCodeSnippet(
      label: 'if-else',
      value: 'if (condition) {\n  \n} else {\n  \n}',
      cursorLocations: {18, 31},
    ),
  ],
);

final langhtml = LanguageSpec(
  name: 'HTML',
  extensions: ['html','htm'],
  details: 'The standard markup language for creating web pages.',
  language: builtinAllLanguages['xml'],
  helloWorld:
  '''
<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8"> 
  <meta name="viewport" content="width=device-width initial-scale=1.0">
  <meta http-equiv="X-UA-Compatible" content="ie=edge">
</head>
<body>
  <h1>Hello World</h1>
</body>
</html>
''',
);
final langcss = LanguageSpec(
  name: 'CSS',
  extensions: ['css'],
  details: 'Used to style and format web pages.',
  language: builtinAllLanguages['css'],
  helloWorld: '/* Hello, World! */',
);
final langscss = LanguageSpec(
  name: 'SCSS',
  extensions: ['scss'],
  details: 'Enhances CSS with features like variables and nesting.',
  language: builtinAllLanguages['scss'],
  helloWorld: '/* Hello, World! */',
);
final langless = LanguageSpec(
  name: 'Less',
  extensions: ['less'],
  details: 'A CSS pre-processor with a more dynamic syntax.',
  language: builtinAllLanguages['less'],
  helloWorld: '/* Hello, World! */',
);
final langphp = LanguageSpec(
  name: 'PHP',
  extensions: ['php'],
  details: 'A server-side language for dynamic web development.',
  language: builtinAllLanguages['php'],
  helloWorld: '<?php echo "Hello, World!"; ?>',
  packages: ['php83'],
  binaries: ['php83'],
  command: 'php83 {file}',
);
final langsql = LanguageSpec(
  name: 'SQL',
  extensions: ['sql'],
  details: 'Used for querying and managing relational databases.',
  language: builtinAllLanguages['sql'],
  helloWorld: '-- Hello, World!',
);
final langxml = LanguageSpec(
  name: 'XML',
  extensions: ['xml'],
  details:'Markup language primarily used to store and transport structured data.',
  language: builtinAllLanguages['xml'],
  helloWorld:'<catalog>\n <book id="1">\n  <title>Learning XML</title>\n  <author>John Doe</author>\n  <price>29.99</price>\n </book>\n</catalog>',
);
final langswift = LanguageSpec(
  name: 'Swift',
  extensions: ['swift'],
  details: 'Apple\'s language for iOS and macOS apps.',
  language: builtinAllLanguages['swift'],
  helloWorld: 'print("Hello, World!")',
);
final langkotlin = LanguageSpec(
  name: 'Kotlin',
  extensions: ['kt', 'kts'],
  details: 'Modern JVM language, popular for Android development.',
  language: builtinAllLanguages['kotlin'],
  helloWorld: 'fun main(){\n println("Hello, World!")\n}',
  packages: ['openjdk21-jdk', 'bash', 'unzip'],
  binaries: ['kotlinc', 'java'],
  installCommand: r'''
if ! command -v kotlinc >/dev/null 2>&1; then
  KOTLIN_VERSION=2.5.0
  KOTLIN_DIR=/opt/kotlin
  echo "Downloading Kotlin $KOTLIN_VERSION ..." >&2
  mkdir -p /opt
  wget -q -O /tmp/kotlin.zip \
    "https://github.com/JetBrains/kotlin/releases/download/v${KOTLIN_VERSION}/kotlin-compiler-${KOTLIN_VERSION}.zip" \
    || { echo "Kotlin download failed." >&2; exit 127; }
  unzip -q /tmp/kotlin.zip -d /opt \
    || { echo "Kotlin unzip failed." >&2; exit 127; }
  rm -f /tmp/kotlin.zip
  ln -sf /opt/kotlinc/bin/kotlinc /usr/local/bin/kotlinc
  ln -sf /opt/kotlinc/bin/kotlin /usr/local/bin/kotlin
fi
''',
  command: 'kotlinc {file} -include-runtime -d /tmp/app.jar && java -jar /tmp/app.jar',
);
final langcsharp = LanguageSpec(
  name: 'C#',
  extensions: ['cs'],
  details: 'A modern, object-oriented language for Windows apps and games.',
  language: builtinAllLanguages['csharp'],
  helloWorld:'using System;\n\nclass Program{\n static void Main(){\n  Console.WriteLine("Hello, World!");\n  }\n }',
  packages: ['mono'],
  binaries: ['mcs','mono'],
  command: 'mcs -out:{out}.exe {file} && mono {out}.exe',
);
final langrust = LanguageSpec(
  name: 'Rust',
  extensions: ['rs'],
  details: 'Focused on performance, safety, and concurrency.',
  language: builtinAllLanguages['rust'],
  helloWorld: 'fn main(){\n println!("Hello, World!");\n}',
  packages: ['gcc', 'musl-dev'],
  binaries: ['rustc', 'cargo'],
  installCommand: r'''
if [ ! -x /opt/rust/cargo/bin/rustc ]; then
  echo "Installing Rust via rustup..." >&2
  export CARGO_HOME=/opt/rust/cargo
  export RUSTUP_HOME=/opt/rust/rustup
  mkdir -p /opt/rust

  wget -q -O /tmp/rustup-init \
    "https://static.rust-lang.org/rustup/dist/aarch64-unknown-linux-musl/rustup-init" \
    || { echo "Rustup download failed." >&2; exit 127; }

  chmod +x /tmp/rustup-init
  /tmp/rustup-init -y --default-toolchain stable --profile minimal --no-modify-path \
    || { echo "Rustup install failed." >&2; exit 127; }
  rm -f /tmp/rustup-init

  ln -sf /opt/rust/cargo/bin/rustc /usr/local/bin/rustc
  ln -sf /opt/rust/cargo/bin/cargo /usr/local/bin/cargo
fi
''',
  command: 'rustc {file} -o /tmp/prog && /tmp/prog',
);
final langgo = LanguageSpec(
  name: 'Go',
  extensions: ['go'],
  details:'Known for simplicity and performance, ideal for concurrent programming.',
  language: builtinAllLanguages['go'],
  helloWorld:'package main\n\nimport "fmt"\n\nfunc main(){\n fmt.Println("Hello, World!")\n}',
  packages: ['go'],
  binaries: ['go'],
  command: 'GOCACHE=/tmp/gocache go run {file}',
);
final langruby = LanguageSpec(
  name: 'Ruby',
  extensions: ['rb'],
  details: 'Dynamic language, often used with the Rails framework.',
  language: builtinAllLanguages['ruby'],
  helloWorld: 'puts "Hello, World!"',
  packages: ['ruby'],
  binaries: ['ruby'],
  command: 'ruby {file}',
);
final langjson = LanguageSpec(
  name: 'Json',
  extensions: ['json'],
  details: 'A lightweight format for data interchange.',
  language: builtinAllLanguages['json'],
  helloWorld: '{ "hello": "world" }',
);
final langmarkdown = LanguageSpec(
  name: 'Markdown',
  extensions: ['md'],
  details: 'A markup language for formatting plain text.',
  language: builtinAllLanguages['markdown'],
  helloWorld: '# Hello, World!',
);
final langyaml = LanguageSpec(
  name: 'Yaml',
  extensions: ['yml','yaml'],
  details: 'A readable data serialization format.',
  language: builtinAllLanguages['yaml'],
  helloWorld: '# Hello, World!',
);
final langr = LanguageSpec(
  name: 'R',
  extensions: ['r'],
  details: 'Used for statistical computing and data visualization.',
  language: builtinAllLanguages['r'],
  helloWorld: 'cat("Hello, World!")',
  packages: ['R'],
  binaries: ['Rscript'],
  command: 'Rscript {file}',
);
final langscala = LanguageSpec(
  name: 'Scala',
  extensions: ['scala'],
  details: 'Combines functional and object-oriented programming.',
  language: builtinAllLanguages['scala'],
  helloWorld:'object Hello{\n def main(args: Array[String]) = {\n  println("Hello, World!")  \n} \n}',
  packages: ['scala'],
  binaries: ['scalac','scala'],
  command: 'scalac -d /tmp {file} && scala -cp /tmp {class}'
);
final langlua = LanguageSpec(
  name: 'Lua',
  extensions: ['lua', 'luau'],
  details:'A lightweight scripting language often used in game development.',
  language: builtinAllLanguages['lua'],
  command: 'lua',
  helloWorld: 'print("Hello, World!")',
);
final langbash = LanguageSpec(
  name: 'Shell',
  extensions: ['sh', 'bash', 'zsh'],
  details: 'A shell scripting language for automating Unix-based tasks.',
  language: builtinAllLanguages['bash'],
  helloWorld: 'echo "Hello, World!"',
  command: 'sh {file}',
);
final langhaskell = LanguageSpec(
  name: 'Haskell',
  extensions: ['hs'],
  details: 'A purely functional language with strong static typing.',
  language: builtinAllLanguages['haskell'],
  helloWorld: 'main = putStrLn "Hello, World!"',
   packages: ['ghc'],
   binaries: ['ghc'],
  command: 'ghc -o {out} {file} && {out}'
);
final langelixir = LanguageSpec(
  name: 'Elixir',
  extensions: ['ex','exs'],
  details: 'A functional language for building scalable applications.',
  language: builtinAllLanguages['elixir'],
  helloWorld: 'IO.puts "Hello, World!"',
  packages: ['elixir'],
  binaries: ['elixir'],
  command: 'elixir {file}'
);
final langobjectivec = LanguageSpec(
  name: 'Objective C',
  extensions: ['m','mm'],
  details: 'Used for macOS and iOS development.',
  language: builtinAllLanguages['objectivec'],
  helloWorld:'#import <Foundation/Foundation.h> \nint main() {\n NSLog(@"Hello, World!");\n return 0;\n}',
  command: 'gcc',
);
final langfsharp = LanguageSpec(
  name: 'Fsharp',
  extensions: ['fsx','fs'],
  details: 'A functional-first language for .NET applications.',
  language: builtinAllLanguages['fsharp'],
  helloWorld: 'printfn "Hello, World!"',
  command: 'mono',
);
final langperl = LanguageSpec(
  name: 'Perl',
  extensions: ['pl'],
  details: 'Known for text processing and system scripting.',
  language: builtinAllLanguages['perl'],
  helloWorld: 'print "Hello, World!";',
  packages: ['perl'],
  binaries: ['perl'],
  command: 'perl {file}',
); 
final langclojure = LanguageSpec(
  name: 'Clojure',
  extensions: ['clj','cljs'],
  details:'A functional language running on the JVM, known for immutability.',
  language: builtinAllLanguages['clojure'],
  helloWorld: '(println "Hello, World!")',
  packages: ['clojure'], binaries: ['clojure'],
  command: 'clojure {file}',
);
final langarduino = LanguageSpec(
  name: 'Arduino',
  extensions: ['ino'],
  details: 'Used to program Arduino microcontrollers for interactive devices.',
  language: builtinAllLanguages['arduino'],
  helloWorld: 'void setup(){\n  Serial.begin(9600);\n} \n\nvoid loop(){\n  Serial.println("Hello, World!");\n  delay(1000);\n}',
);
final langx86asm = LanguageSpec(
  name: 'x86 assembly',
  extensions: ['asm'],
  details: 'Low-level language for x86 processors.',
  language: builtinAllLanguages['x86asm'],
  helloWorld:'mov eax, 0 \nmov ebx, 4 \nmov ecx, msg \nmov edx, 13 \nint 0x80 \nret \nmsg db "Hello, World!", 0',
);
final langarmasm = LanguageSpec(
  name: 'ARM assembly',
  extensions: ['s','S'],
  details:'Low-level language for ARM processors, common in embedded systems.',
  language: builtinAllLanguages['armasm'],
  helloWorld:'.section .data \nmsg: .asciz "Hello, World!" \n.section .text \n.global _start \n_start: \nldr r0, =msg \nmov r7, #4 \nsvc #0',
);
final langavrasm = LanguageSpec(
  name: 'AVR assembly',
  extensions: ['asm'],
  details: 'Assembly language for AVR microcontrollers in embedded systems.',
  language: builtinAllLanguages['avrasm'],
  helloWorld:'.section .data \nmsg: .asciz "Hello, World!" \n.section .text \n.global _start \n_start: \nldi r16, low(msg) \nout 0x20, r16 \nldi r16, high(msg) \nout 0x21, r16',
);
final langcoffeescript = LanguageSpec(
  name: 'Coffeescript',
  extensions: ['coffee'],
  details: 'Compiles to JavaScript, offering a cleaner syntax.',
  language: builtinAllLanguages['coffeescript'],
  helloWorld: 'console.log "Hello, World!"',
  command: 'coffee',
);
final langaccesslog = LanguageSpec(
  name: 'Access Log',
  extensions: ['log'],
  details: 'Common format for logging web server requests.',
  language: builtinAllLanguages['accesslog'],
  helloWorld: '# Placeholder for Hello, World!',
);
final langada = LanguageSpec(
  name: 'Ada',
  extensions: ['ada'],
  details: 'A structured, statically typed, high-level language.',
  language: builtinAllLanguages['ada'],
  helloWorld: 'with Ada.Text_IO; use Ada.Text_IO;\nbegin\n  Put_Line("Hello, World!");\nend;',
  packages: ['gcc-ada'],
  binaries: ['gnatmake'],
  command: 'gnatmake -o {out} {file} && {out}',
);
final langangelscript = LanguageSpec(
  name: 'AngelScript',
  extensions: ['as'],
  details: 'A scripting language designed for game development.',
  language: builtinAllLanguages['angelscript'],
  helloWorld: 'void main() {\n print("Hello, World!");\n}',
);
final langbrainfuck = LanguageSpec(
  name: 'Brainfuck',
  extensions: ['bf'],
  details: 'A minimalist, esoteric programming language.',
  language: builtinAllLanguages['brainfuck'],
  helloWorld: '++++++++[>++++[>++>+++>+++>+<<<<-]>+>+>->>+<<]<-]>>.>---.+++++++..+++.>>.<-.<.+++.------.--------.>>+.>++.',
);
final langcmake = LanguageSpec(
  name: 'CMake',
  extensions: ['cmake'],
  details: 'Cross-platform build system.',
  language: builtinAllLanguages['cmake'],
  helloWorld: '# Placeholder for Hello, World!',
);
final langd = LanguageSpec(
  name: 'D',
  extensions: ['d'],
  details: 'A system programming language with C-like syntax and features.',
  language: builtinAllLanguages['d'],
  helloWorld: 'import std.stdio; void main() { writeln("Hello, World!"); }',
);
final langerlang = LanguageSpec(
  name: 'Erlang',
  extensions: ['erl'],
  details: 'A language for building scalable, fault-tolerant systems.',
  language: builtinAllLanguages['erlang'],
  helloWorld: 'io:format("Hello, World!~n").',
);
final langfortran = LanguageSpec(
  name: 'Fortran',
  extensions: ['f90'],
  details: 'A language for numerical and scientific computing.',
  language: builtinAllLanguages['fortran'],
  helloWorld: 'program hello\n  print *, "Hello, World!"\nend program hello',
  packages: ['gfortran'],
  binaries: ['gfortran'],
  command: 'gfortran {file} -o {out} && {out}',
);
final langgradle = LanguageSpec(
  name: 'Gradle',
  extensions: ['gradle'],
  details: 'Configuration file used for Android development.',
  language: builtinAllLanguages['gradle'],
  helloWorld: 'program hello\n  print *, "Hello, World!"\nend program hello',
);
final langgroovy = LanguageSpec(
  name: 'Groovy',
  extensions: ['groovy'],
  details: 'A language for the JVM with dynamic and static features.',
  language: builtinAllLanguages['groovy'],
  helloWorld: 'println "Hello, World!"',
);
final langjulia = LanguageSpec(
  name: 'Julia',
  extensions: ['jl'],
  details: 'A high-performance language for technical computing.',
  language: builtinAllLanguages['julia'],
  helloWorld: 'println("Hello, World!")',
);
final langlisp = LanguageSpec(
  name: 'Lisp',
  extensions: ['lisp'],
  details: 'A family of functional, symbolic programming languages.',
  language: builtinAllLanguages['lisp'],
  helloWorld: '(print "Hello, World!")',
);
final langverilog = LanguageSpec(
  name: 'Verilog',
  extensions: ['v'],
  details: 'A hardware description language used in digital design.',
  language: builtinAllLanguages['verilog'],
  helloWorld: 'module hello;\ninitial begin\n  \$display("Hello, World!");\nend\nendmodule',
);
final langZig = LanguageSpec(
  name: 'Zig',
  extensions: ['zig'],
  details: 'Zig is a general-purpose programming language and toolchain for maintaining robust, optimal and reusable software.',
  language: langzig,
  helloWorld: 'const std = @import("std");\npub fn main() void {\n  std.debug.print("Hello, World!", .{});\n}',
  packages: ['zig'],
  binaries: ['zig'],
  command: 'zig run {file}',
);
final langOCaml = LanguageSpec(
  name: 'OCaml',
  extensions: ['ml', 'mli'],
  details: 'An industrial-strength functional programming language with an emphasis on expressiveness and safety.',
  language: builtinAllLanguages['ocaml'],
  helloWorld: 'let () = print_endline "Hello, World!"',
  packages: ['ocaml'],
  binaries: ['ocaml'],
  command: 'ocaml {file}'
);

List<LanguageSpec> languages = [
  langtxt,
  langpython,
  langjavascript,
  langtypescript,
  langjava,
  langc,
  langcpp,
  langH,
  langcsharp,
  langgo,
  langrust,
  langphp,
  langkotlin,
  langdart,
  langswift,
  langruby,
  langhtml,
  langcss,
  langjson,
  langscss,
  langsql,
  langmarkdown,
  langyaml,
  langxml,
  langless,
  langbash,
  langr,
  langlua,
  langjulia,
  langperl,
  langcoffeescript,
  langscala,
  langgroovy,
  langgradle,
  langobjectivec,
  langZig,
  langelixir,
  langerlang,
  langhaskell,
  langfsharp,
  langOCaml,
  langclojure,
  langlisp,
  langarduino,
  langverilog,
  langx86asm,
  langarmasm,
  langavrasm,
  langfortran,
  langada,
  langd,
  langcmake,
  langangelscript,
  langaccesslog,
  langbrainfuck,
  langjsx,
  langtsx,
];