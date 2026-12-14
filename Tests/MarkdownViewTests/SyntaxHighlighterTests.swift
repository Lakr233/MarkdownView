import Foundation
@testable import MarkdownView
import Testing

struct SyntaxHighlighterTests {
    private func tokens(_ code: String, _ language: String?) -> [(text: String, token: SyntaxToken)] {
        let map = SyntaxHighlighter.highlight(code, language: language), text = code as NSString
        return map.keys.sorted { $0.location < $1.location }.compactMap { range in
            map[range].map { (text.substring(with: range), $0) }
        }
    }

    private func expectKinds(
        _ code: String,
        _ language: String?,
        _ expected: [(String, SyntaxToken?)],
        sourceLocation: SourceLocation = #_sourceLocation,
    ) {
        let found = tokens(code, language)
        for (piece, kind) in expected {
            #expect(found.first { $0.text == piece }?.token == kind, "token \(piece) in \(language ?? "nil")", sourceLocation: sourceLocation)
        }
    }

    @Test(arguments: [
        ("swift", "let x = 1"),
        ("c", "#include <stdio.h>\nint main(void) { return 0; }"),
        ("cpp", "template <typename T> class Box {};"),
        ("objc", "@interface Foo : NSObject\n@end"),
        ("csharp", "public class Foo { int x = 1; }"),
        ("java", "public static void main(String[] args) {}"),
        ("kotlin", "fun main() { val x = 1 }"),
        ("go", "func main() { fmt.Println(\"hi\") }"),
        ("rust", "fn main() { let x: i32 = 1; }"),
        ("javascript", "const x = `hi ${name}`;"),
        ("typescript", "interface Foo { bar: string }"),
        ("python", "def main():\n    return None"),
        ("ruby", "def main\n  puts 'hi'\nend"),
        ("bash", "if [ -f \"$FILE\" ]; then echo ok; fi"),
        ("sql", "SELECT id FROM users WHERE id = 1;"),
        ("lua", "local x = nil -- none"),
        ("haskell", "main = putStrLn \"hi\" -- greet"),
        ("json", "{\"id\": 1, \"ok\": true}"),
        ("yaml", "name: app\nreplicas: 3"),
        ("toml", "[package]\nname = \"app\""),
        ("css", ".a { color: #fff; margin: 0 auto; }"),
        ("html", "<div class=\"a\">text</div>"),
        ("diff", "-old\n+new"),
        ("dockerfile", "FROM swift:6.2\nRUN swift build"),
        ("makefile", "all:\n\techo $(CC) # build"),
        ("php", "<?php echo $name; ?>"),
        ("dart", "void main() { print('hi'); }"),
        ("unknown-language", "if (x) { return 1; }"),
    ])
    func `Every language in the catalog colours its sample`(language: String, code: String) {
        #expect(!SyntaxHighlighter.highlight(code, language: language).isEmpty)
    }

    @Test
    func `Language dispatch handles empty, plain text, and case-insensitive first words`() {
        #expect(!SyntaxHighlighter.highlight("let x = \"a\" // b", language: nil).isEmpty)
        #expect(!SyntaxHighlighter.highlight("let x = \"a\" // b", language: "").isEmpty)
        for lang in ["text", "plaintext", "txt", "output", "markdown"] {
            #expect(SyntaxHighlighter.highlight("let x = \"a\" // b", language: lang).isEmpty)
        }
        expectKinds("func a()", "Swift title=\"A\"", [("func", .keyword)])
    }

    @Test
    func `Swift, numbers, UTF-16 ranges, stray apostrophes, and streaming unterminated tokens`() {
        expectKinds("""
        @MainActor
        func load(_ query: String) -> Int {
            return 42 // done
        }
        let name = "a \\"quoted\\" word"
        """, "swift", [
            ("@MainActor", .meta), ("func", .keyword), ("load", .number), ("String", .type),
            ("return", .keyword), ("42", .number), ("// done", .comment),
            ("\"a \\\"quoted\\\" word\"", .string), ("query", nil),
        ])
        expectKinds("x = it's + 1", "swift", [("1", .number)])
        expectKinds("a /* still typing", "swift", [("/* still typing", .comment)])
        expectKinds("x = \"\"\"doc\nmore", "python", [("\"\"\"doc\nmore", .string)])
        expectKinds("let 名字 = \"中文😀\" // 注释", "swift", [("\"中文😀\"", .string), ("// 注释", .comment), ("名字", nil)])
        #expect(tokens("a = 0x1F + 2.5e-3 + 1_000; for i in 1..5 {}", "swift").filter { $0.token == .number }.map(\.text) == ["0x1F", "2.5e-3", "1_000", "1", "5"])
    }

    @Test
    func `JSON, YAML, SQL, Shell, Markup, Rust, C directives, and Diff token rules`() {
        expectKinds("{\"name\": \"value\", \"n\": 1, \"ok\": null}", "json", [
            ("\"name\"", .attribute), ("\"value\"", .string), ("1", .number), ("null", .keyword),
        ])
        expectKinds("app-name: demo # the name\nreplicas: 3", "yaml", [
            ("app-name", .attribute), ("# the name", .comment), ("3", .number),
        ])
        expectKinds("SELECT 1", "sql", [("SELECT", .keyword)])
        expectKinds("select 1 -- note", "sql", [("select", .keyword), ("-- note", .comment)])
        expectKinds("echo $HOME ${name} $# # done", "bash", [
            ("$HOME", .variable), ("${name}", .variable), ("$#", .variable), ("# done", .comment),
        ])
        let html = "<!-- note --><div class=\"a\">it's text</div>"
        expectKinds(html, "html", [("<!-- note -->", .comment), ("div", .keyword), ("class", .attribute), ("\"a\"", .string)])
        #expect(tokens(html, "html").allSatisfy { !$0.text.contains("text") })
        #expect(tokens("fn f<'a>(x: &'a str) -> char { 'x' }", "rust").filter { $0.token == .string }.map(\.text) == ["'x'"])
        expectKinds("#include <stdio.h>", "c", [("#include", .meta)])
        expectKinds("#  define X 1", "c", [("#  define", .meta)])
        expectKinds("#[derive(Debug)]\nstruct A;", "rust", [("#[derive(Debug)]", .meta)])
        expectKinds("@@ -1 +1 @@\n-old\n+new\n same", "diff", [
            ("@@ -1 +1 @@", .meta), ("-old", .string), ("+new", .comment), (" same", nil),
        ])
    }
}
