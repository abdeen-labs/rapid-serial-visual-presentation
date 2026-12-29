// Finds the text worth reading on a web page: the person's selection if
// they made one, or else the page's article, with its title.
//
// Safari runs this on the page being shared (NSExtensionJavaScriptPreprocessingFile)
// and hands the result to the extension. The extension runs the same file in
// its own web view for links shared from other apps. The keys of the result
// match SharedItem.PageKey.
var StrobeArticle = (function () {
    "use strict";

    // Elements whose text is read as a paragraph.
    var BLOCKS = "p, h1, h2, h3, h4, h5, h6, li, blockquote, pre, dd, dt";
    // Blocks that are read even while hidden: many sites collapse the rest
    // of an article behind a Read More button. Hidden lists are menus and
    // category links.
    var PROSE = "p, h1, h2, h3, h4, h5, h6, blockquote";
    // Page furniture: never part of the article. Tables are skipped too, as
    // they are in EPUBs; read a word at a time, they're noise. "until-found"
    // marks the closed sections of an article (as on Wikipedia's phone site),
    // which are part of it. That site's Article and Talk tabs are a plain list.
    var SKIPPED = "nav, aside, footer, form, figure, table, button, dialog, noscript, script, style, template, " +
        "[role=navigation], [role=complementary], [role=contentinfo], [aria-hidden=true], [hidden]:not([hidden=until-found i]), " +
        ".minerva__tab-container";
    var JUNK_NAME = /(^|[\s_-])(ad|ads|advert|banner|breadcrumbs?|caption|carousel|comments?|cookie|footer|gallery|masthead|menu|newsletter|paywall|promo|related|share|sharing|sidebar|signup|slideshow|social|sponsored|subscribe|toolbar)([\s_-]|$)/i;
    // Between a headline and the site name in a page title.
    var TITLE_SEPARATORS = [" | ", " - ", " \u2013 ", " \u2014 ", " \u00b7 ", " :: "];
    // Footnote markers such as [1], [a], and [citation needed].
    var FOOTNOTE = /\[(?:\d+|[a-z]|citation needed|note \d+)\]/gi;
    // Plenty for any article, and small enough for an extension's memory.
    var MAX_LENGTH = 2000000;

    function collapse(text) {
        return (text || "").replace(/\s+/g, " ").trim();
    }

    function wordCount(text) {
        var trimmed = collapse(text);
        return trimmed ? trimmed.split(" ").length : 0;
    }

    function meta(selector) {
        var element = document.querySelector(selector);
        return element ? collapse(element.getAttribute("content")) : "";
    }

    // The headline, without the site name many pages append to it.
    function title(root) {
        var heading = (root && root.querySelector("h1")) || document.querySelector("h1");
        var headline = heading ? collapse(heading.innerText) : "";
        var text = meta('meta[property="og:title"]') || meta('meta[name="twitter:title"]') ||
            collapse(document.title) || headline;
        var siteName = meta('meta[property="og:site_name"]');
        for (var i = 0; i < TITLE_SEPARATORS.length; i++) {
            var separator = TITLE_SEPARATORS[i];
            if (headline && text.indexOf(headline + separator) === 0) return headline;
            if (siteName && text.length > (separator + siteName).length &&
                text.slice(-(separator + siteName).length) === separator + siteName) {
                return text.slice(0, -(separator + siteName).length);
            }
        }
        return text;
    }

    function isSkipped(element, root) {
        for (var node = element; node && node !== root; node = node.parentElement) {
            if (node.matches(SKIPPED)) return true;
            var name = (node.id || "") + " " + (typeof node.className === "string" ? node.className : "");
            if (JUNK_NAME.test(name)) return true;
        }
        return false;
    }

    // Text in <p> elements under `element`, the measure of an article.
    function paragraphLength(element) {
        var total = 0;
        var paragraphs = element.querySelectorAll("p");
        for (var i = 0; i < paragraphs.length; i++) {
            total += collapse(paragraphs[i].textContent).length;
        }
        return total;
    }

    // The element holding the article: a marked-up article if there is one
    // with real text, or else the element whose paragraphs hold the most text.
    function articleRoot() {
        var best = null;
        var bestLength = 0;
        var marked = document.querySelectorAll('article, [itemprop="articleBody"], main, [role="main"]');
        for (var i = 0; i < marked.length; i++) {
            var length = paragraphLength(marked[i]);
            if (length > bestLength) {
                best = marked[i];
                bestLength = length;
            }
        }
        if (best && bestLength >= 500) return best;

        var scores = new Map();
        var paragraphs = document.body ? document.body.querySelectorAll("p") : [];
        for (var j = 0; j < paragraphs.length; j++) {
            var paragraph = paragraphs[j];
            var textLength = collapse(paragraph.textContent).length;
            if (textLength < 80) continue;
            var parent = paragraph.parentElement;
            if (!parent) continue;
            scores.set(parent, (scores.get(parent) || 0) + textLength);
            if (parent.parentElement) {
                scores.set(parent.parentElement, (scores.get(parent.parentElement) || 0) + textLength / 2);
            }
        }
        var top = null;
        var topScore = 0;
        scores.forEach(function (score, element) {
            if (score > topScore) {
                top = element;
                topScore = score;
            }
        });
        return top || best || document.body;
    }

    // A block's text as it shows. Browsers don't lay out a closed section
    // (hidden="until-found"), so innerText is empty there; its text is put
    // together from what the page's styles don't hide.
    function blockText(block) {
        if (block.innerText.trim() || !block.closest("[hidden=until-found i]")) return block.innerText;
        var walker = document.createTreeWalker(block, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
            acceptNode: function (node) {
                return node.nodeType === Node.ELEMENT_NODE && getComputedStyle(node).display === "none"
                    ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
            }
        });
        var text = "";
        while (walker.nextNode()) {
            var node = walker.currentNode;
            if (node.nodeType === Node.TEXT_NODE) text += node.data;
            else if (node.matches("br, li, p, div, dd, dt")) text += "\n";
        }
        return text;
    }

    function articleText(root) {
        if (!root) return "";
        var paragraphs = [];
        var last = null;
        var blocks = root.querySelectorAll(BLOCKS);
        for (var i = 0; i < blocks.length; i++) {
            var block = blocks[i];
            // A block inside another block is read as part of the outer one.
            if (block.parentElement && block.parentElement.closest(BLOCKS) &&
                root.contains(block.parentElement.closest(BLOCKS))) continue;
            if (isSkipped(block, root)) continue;
            if (block.getClientRects().length === 0 && !block.matches(PROSE)) continue;
            var shown = blockText(block);
            var text = block.matches("pre") ? shown.trim() : collapse(shown.replace(FOOTNOTE, ""));
            if (!text || text === last) continue;
            paragraphs.push(text);
            last = text;
        }
        var joined = paragraphs.join("\n\n");
        // Articles laid out without paragraph elements: take the whole root.
        var whole = root.innerText || "";
        if (wordCount(joined) < wordCount(whole) * 0.3) joined = whole.trim();
        return joined.slice(0, MAX_LENGTH);
    }

    // Schema.org types whose author is the article's.
    var ARTICLE_TYPE = /(Article|BlogPosting|Report|Posting|Review|Book|Chapter|CreativeWork|WebPage)$/;
    // Longer than any byline; a longer match is the wrong element.
    var MAX_BYLINE = 150;

    // The person names a JSON-LD author value holds: a name, a Person, or a
    // list of either. Organizations (often the site itself) don't count.
    function personNames(value) {
        if (!value) return [];
        if (typeof value === "string") return [value];
        if (Array.isArray(value)) {
            var all = [];
            for (var i = 0; i < value.length; i++) all = all.concat(personNames(value[i]));
            return all;
        }
        if (typeof value === "object") {
            var types = [].concat(value["@type"] || []).join(" ");
            if (/Organization/.test(types)) return [];
            return typeof value.name === "string" ? [value.name] : [];
        }
        return [];
    }

    // The author of the first article the page's JSON-LD describes.
    function structuredAuthors() {
        var scripts = document.querySelectorAll('script[type="application/ld+json"]');
        var queue = [];
        for (var i = 0; i < scripts.length; i++) {
            try {
                queue.push(JSON.parse(scripts[i].textContent));
            } catch (error) {}
        }
        for (var seen = 0; queue.length && seen < 500; seen++) {
            var node = queue.shift();
            if (!node || typeof node !== "object") continue;
            if (Array.isArray(node)) {
                queue = queue.concat(node);
                continue;
            }
            if (node["@graph"]) queue = queue.concat(node["@graph"]);
            var types = [].concat(node["@type"] || []);
            for (var t = 0; t < types.length; t++) {
                if (typeof types[t] === "string" && ARTICLE_TYPE.test(types[t])) {
                    var names = personNames(node.author);
                    if (names.length) return names;
                }
            }
        }
        return [];
    }

    // An element's own text, as written: textContent ignores CSS that
    // capitalizes a byline for show.
    function elementText(element) {
        if (!element) return "";
        var named = element.querySelector('[itemprop="name"]');
        var text = collapse((named && (named.getAttribute("content") || named.textContent)) ||
            element.getAttribute("content") || element.textContent);
        return text.length <= MAX_BYLINE ? text : "";
    }

    // Who wrote the article: its structured data, then the author meta tags,
    // then marked-up author elements, then a byline element. Names are
    // separated by semicolons; the app cleans them. A name that is only the
    // site's, or a link, doesn't count.
    function byline(root) {
        var siteName = (meta('meta[property="og:site_name"]') || meta('meta[name="application-name"]')).toLowerCase();
        function usable(name) {
            var text = collapse(name);
            return text && text.length <= MAX_BYLINE && text.toLowerCase() !== siteName &&
                !/^https?:|^www\.|\//i.test(text);
        }
        var names = structuredAuthors().filter(usable);
        if (names.length) return names.join("; ");
        var metas = ['meta[name="author"]', 'meta[name="parsely-author"]', 'meta[name="sailthru.author"]',
            'meta[property="article:author"]', 'meta[name="byl"]', 'meta[name="dc.creator" i]'];
        for (var i = 0; i < metas.length; i++) {
            var value = meta(metas[i]);
            if (usable(value)) return value;
        }
        var scope = root && root !== document.body ? [root, document] : [document];
        var selectors = ['[itemprop="author"]', '[rel="author"]', ".byline, .article-byline, [class*='byline']"];
        for (var s = 0; s < selectors.length; s++) {
            for (var c = 0; c < scope.length; c++) {
                var text = elementText(scope[c].querySelector(selectors[s]));
                if (usable(text)) return text;
            }
        }
        return "";
    }

    function extract() {
        var selection = window.getSelection ? String(window.getSelection()).trim() : "";
        if (selection) {
            return { title: title(null), text: selection.slice(0, MAX_LENGTH), url: document.URL, isSelection: true };
        }
        var root = articleRoot();
        var author = "";
        try {
            author = byline(root);
        } catch (error) {}
        return { title: title(root), text: articleText(root), url: document.URL, isSelection: false, byline: author };
    }

    return { extract: extract };
})();

var ExtensionPreprocessingJS = {
    run: function (parameters) {
        var result;
        try {
            result = StrobeArticle.extract();
        } catch (error) {
            result = { title: document.title, text: document.body ? document.body.innerText : "", url: document.URL, isSelection: false };
        }
        parameters.completionFunction(result);
    },
    finalize: function () {}
};
