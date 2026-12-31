package com.abdeen.strobe.importing

import com.abdeen.strobe.engine.BlockEnds
import com.abdeen.strobe.engine.Chapter
import com.abdeen.strobe.engine.Tokenizer
import org.commonmark.ext.footnotes.FootnoteDefinition
import org.commonmark.ext.footnotes.FootnotesExtension
import org.commonmark.ext.gfm.strikethrough.StrikethroughExtension
import org.commonmark.ext.gfm.tables.TableCell
import org.commonmark.ext.gfm.tables.TablesExtension
import org.commonmark.ext.task.list.items.TaskListItemsExtension
import org.commonmark.node.AbstractVisitor
import org.commonmark.node.Code
import org.commonmark.node.FencedCodeBlock
import org.commonmark.node.Heading
import org.commonmark.node.Image
import org.commonmark.node.IndentedCodeBlock
import org.commonmark.node.Link
import org.commonmark.node.ListItem
import org.commonmark.node.Node
import org.commonmark.node.Paragraph
import org.commonmark.node.SoftLineBreak
import org.commonmark.node.HardLineBreak
import org.commonmark.node.Text
import org.commonmark.parser.Parser

/**
 * Markdown extractor backed by commonmark-java with GFM tables, strikethrough,
 * task lists, footnotes, YAML/TOML front matter stripping, and wiki-link handling.
 * Skips TextCleaner because Markdown's AST already separates prose from chrome.
 */
object MarkdownTextExtractor {
    private val FRONT_MATTER_YAML = Regex("""\A---\r?\n(.*?)\r?\n---\r?\n?""", RegexOption.DOT_MATCHES_ALL)
    private val FRONT_MATTER_TOML = Regex("""\A\+\+\+\r?\n(.*?)\r?\n\+\+\+\r?\n?""", RegexOption.DOT_MATCHES_ALL)
    private val WIKI_LINK = Regex("""\[\[([^\]|]+)(?:\|([^\]]+))?\]\]""")

    private val parser: Parser = Parser.builder()
        .extensions(
            listOf(
                TablesExtension.create(),
                StrikethroughExtension.create(),
                TaskListItemsExtension.create(),
                FootnotesExtension.create(),
            )
        )
        .build()

    fun extract(rawText: String): ImportResult {
        var title: String? = null
        var author: String? = null
        var body = PlainTextParagraphs.normalizeLineEnds(rawText)

        // Strip YAML or TOML front matter and extract title/author
        val fmMatch = FRONT_MATTER_YAML.find(body) ?: FRONT_MATTER_TOML.find(body)
        if (fmMatch != null) {
            val fm = fmMatch.groupValues[1]
            for (line in fm.lines()) {
                val m = Regex("""^\s*(title|author|authors)\s*[:=]\s*(.+?)\s*$""", RegexOption.IGNORE_CASE).find(line)
                    ?: continue
                val key = m.groupValues[1].lowercase()
                val value = m.groupValues[2].trim().trim('"', '\'', '[', ']')
                if (value.isNotEmpty()) {
                    if (key == "title" && title == null) title = value
                    if ((key == "author" || key == "authors") && author == null) {
                        author = AuthorNames.clean(value.split(","))
                    }
                }
            }
            body = body.substring(fmMatch.range.last + 1)
        }

        // Replace Obsidian wiki links [[target|alias]] -> alias (or target)
        body = WIKI_LINK.replace(body) { m -> m.groupValues[2].ifEmpty { m.groupValues[1] } }

        val document = parser.parse(body)
        val words = ArrayList<String>()
        val chapters = ArrayList<Chapter>()
        val blockEnds = BlockEnds.Builder()
        val carry = ArrayDeque<String>()
        val footnotes = ArrayList<Node>()
        var loneH1Title: String? = null
        var h1Count = 0

        fun collectPlainText(node: Node, out: StringBuilder) {
            when (node) {
                is Text -> out.append(node.literal)
                is Code -> out.append(node.literal)
                is Image -> if (!node.title.isNullOrBlank()) out.append(node.title) else {
                    var c = node.firstChild
                    while (c != null) { collectPlainText(c, out); c = c.next }
                }
                is SoftLineBreak, is HardLineBreak -> out.append(' ')
                is FencedCodeBlock, is IndentedCodeBlock -> Unit
                else -> {
                    var c = node.firstChild
                    while (c != null) { collectPlainText(c, out); c = c.next }
                }
            }
        }

        fun emitBlock(node: Node, kind: BlockEnds.Kind, asChapter: Boolean = false) {
            val sb = StringBuilder()
            collectPlainText(node, sb)
            val text = sb.toString().trim()
            if (text.isEmpty()) return
            val start = words.size
            if (asChapter) chapters.add(Chapter(text, start))
            Tokenizer.appendTokenizedText(text, words, carry, startsBlock = true)
            while (carry.isNotEmpty()) words.add(carry.removeFirst())
            if (words.size > start) {
                blockEnds.mark(words.lastIndex, kind)
            }
        }

        document.accept(object : AbstractVisitor() {
            override fun visit(heading: Heading) {
                if (heading.level == 1) {
                    h1Count++
                    if (h1Count == 1) {
                        val sb = StringBuilder()
                        collectPlainText(heading, sb)
                        loneH1Title = sb.toString().trim().takeIf { it.isNotEmpty() }
                    }
                }
                emitBlock(heading, BlockEnds.Kind.BLOCK, asChapter = true)
            }

            override fun visit(paragraph: Paragraph) {
                if (paragraph.parent is FootnoteDefinition) return
                emitBlock(paragraph, BlockEnds.Kind.BLOCK)
            }

            override fun visit(listItem: ListItem) {
                // Only emit leaf text directly if no nested paragraph visitor handles it
                val hasParagraph = generateSequence(listItem.firstChild) { it.next }.any { it is Paragraph }
                if (!hasParagraph) {
                    emitBlock(listItem, BlockEnds.Kind.BLOCK)
                } else {
                    visitChildren(listItem)
                }
            }

            override fun visit(fencedCodeBlock: FencedCodeBlock) = Unit // Skip code blocks
            override fun visit(indentedCodeBlock: IndentedCodeBlock) = Unit

            override fun visit(link: Link) {
                visitChildren(link) // Read link text, drop URL destination
            }

            override fun visit(customBlock: org.commonmark.node.CustomBlock) {
                when (customBlock) {
                    is FootnoteDefinition -> footnotes.add(customBlock)
                    else -> visitChildren(customBlock)
                }
            }

            override fun visit(customNode: org.commonmark.node.CustomNode) {
                when (customNode) {
                    is TableCell -> emitBlock(customNode, BlockEnds.Kind.CELL)
                    else -> visitChildren(customNode)
                }
            }
        })

        // Append footnotes at end
        for (fn in footnotes) {
            emitBlock(fn, BlockEnds.Kind.BLOCK)
        }

        if (title == null && h1Count == 1) {
            title = loneH1Title
        }

        return ImportResult(
            words = words,
            complexityScores = FloatArray(0),
            chapters = chapters,
            sourceType = DocumentSourceType.MARKDOWN,
            title = title,
            blockEnds = blockEnds.build(),
            author = author,
        )
    }
}
