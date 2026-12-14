/// Semantic token kind recorded in a highlight map; ``MarkdownTheme/Syntax`` maps each case to a colour.
public enum SyntaxToken: Hashable, CaseIterable, Sendable {
    case comment, keyword, string, number, type, attribute, meta, variable
}
