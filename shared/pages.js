// Injected into the wikitree.com pages the app shows in its page sheet (profiles, G2G, help pages),
// before the page draws. It changes only how the site looks on a phone; the website is untouched.
// It works with or without the WikiTree Browser Extension on the page.
(function () {
    if (window.__wtPages || !/^\/g2g(\/|$)/.test(location.pathname)) return;
    window.__wtPages = true;

    // Phones only (the shorter side under 600px, as in shell.js).
    var PHONE = "@media (max-width: 599px), (max-height: 599px)";
    var ITEM = "html body .qa-q-list-item ";

    // G2G's question lists put two large boxes (votes, answers) in a column of their own, so a
    // title had about half of a phone's width. When a long tag did not fit beside them, that
    // question's text dropped below the boxes instead and left an empty space next to them. Here
    // each question is one column: the title, one line with votes, answers and views, who and
    // when, then the tags. The site's wrappers get display: contents so that all of these are
    // items of the same flex row, put in order below. The site's and WBE's own colours for these
    // boxes are !important, so the ones here are too.
    var css = PHONE + " {" + [
        ITEM + "{ padding: 12px 8px !important; margin: 0 -8px !important; border-bottom: 1px solid rgba(128,128,128,.35); }",
        ITEM + "> .row { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; margin: 0; }",
        [".row > .col-auto:has(> .qa-q-item-stats)", ".row > .col:has(> .qa-q-item-main)", ".qa-q-item-stats",
            ".qa-q-item-main", ".qa-q-item-main > .row", ".qa-q-item-main > .row > div", ".g2g-q-voting",
            ".g2g-q-a-count"].map(function (s) { return ITEM + s; }).join(", ") + " { display: contents !important; }",
        // Anything else the site adds to a question (its text, moderators' buttons) goes last.
        ITEM + ".qa-q-item-main > * { order: 7; flex: 0 0 100%; min-width: 0; max-width: 100%; padding: 0; }",
        ITEM + ".qa-q-item-title { order: 1; flex: 0 0 100%; min-width: 0; font-size: 1.125rem !important; line-height: 1.3 !important; overflow-wrap: anywhere; }",
        ITEM + ".g2g-q-voting .box { order: 2; }",
        ITEM + ".g2g-q-a-count .box { order: 3; }",
        ITEM + ".qa-q-item-main > .row small { order: 4; margin-left: 2px; opacity: .8; }",
        ITEM + ".qa-q-item-main > small { order: 5; font-size: .8125rem; line-height: 1.45; opacity: .8; }",
        ITEM + ".qa-q-item-tags { order: 6; margin: 0; }",
        // The boxes become pills. Yellow stays for "no answers yet" and green for "answer
        // selected"; votes and other answer counts are the site's light grey.
        ITEM + ":is(.g2g-q-voting, .g2g-q-a-count) .box.rounded.rounded { width: auto; margin: 0; padding: 2px 9px !important; border: 0; border-radius: 999px !important; font-size: .8125rem !important; line-height: 1.4; background-color: rgb(240,240,235) !important; color: rgb(37,66,45) !important; }",
        ITEM + ".g2g-q-a-count .box.rounded.rounded:has(.qa-a-count-zero) { background-color: rgb(255,238,153) !important; }",
        ITEM + ".g2g-q-a-count .box.rounded.rounded:has(.qa-a-count-selected) { background-color: rgb(225,240,180) !important; }",
        ITEM + ".qa-a-count-selected::after { content: ' \\2713'; font-weight: bold; }",
        ITEM + ":is(.qa-netvote-count-data, .qa-a-count-data) { display: inline; font-size: inherit; }",
        ITEM + ".qa-voting .row { margin: 0; flex-wrap: nowrap; }",
        ITEM + ".qa-voting .row > * { padding: 0; }",
        // Votes as an arrow and a number (see markVotes), when there is nothing to press there.
        ITEM + ".qa-voting[data-wt-votes]::before { content: attr(data-wt-votes); font-weight: bold; }",
        ITEM + ".qa-voting[data-wt-votes] > * { display: none; }",
        // Smaller tags, close together.
        ITEM + ".qa-q-item-tag-list { display: flex; flex-wrap: wrap; gap: 4px; }",
        ITEM + ".qa-q-item-tag-item { margin: 0 !important; padding: 0 !important; line-height: 1.3; min-width: 0; max-width: 100%; }",
        ITEM + ".qa-q-item-tag-item a { display: block; padding: 2px 7px !important; border-radius: 6px; font-size: .6875rem !important; overflow-wrap: anywhere; white-space: normal; }",
        // A smaller page title, and the tabs on one line that scrolls sideways to the screen's edge.
        "html body .qa-body-wrapper .qa-main-heading h1 { font-size: 1.25rem !important; line-height: 1.25; margin: 0 0 8px -8px !important; padding: 0 !important; }",
        "html body .qa-nav-main .tabs--header :is(.container-lg, .row, .col) { margin: 0; padding: 0; min-width: 0; max-width: 100%; }",
        "html body .qa-nav-main nav.nav-tabs { display: flex; flex-wrap: nowrap !important; justify-content: flex-start !important; overflow-x: auto; overflow-y: hidden; scrollbar-width: none; padding: 0 12px; -webkit-overflow-scrolling: touch; }",
        "html body .qa-nav-main nav.nav-tabs::-webkit-scrollbar { display: none; }",
        "html body .qa-nav-main nav.nav-tabs .nav-link { flex: 0 0 auto; font-size: .875rem; padding: 6px 8px !important; margin-right: 4px; white-space: nowrap; }"
    ].join("\n") + "}";

    var style = document.createElement("style");
    style.id = "wt-pages-style";
    style.textContent = css;
    // This can run before the page has even its <html>: then add the style as soon as it does.
    if (document.documentElement) document.documentElement.appendChild(style);
    else new MutationObserver(function (_, seen) {
        if (!document.documentElement) return;
        seen.disconnect();
        if (!style.isConnected) document.documentElement.appendChild(style);
    }).observe(document, { childList: true });

    // "+2 votes" is shown as an arrow and 2. The page's own text stays in place, hidden, in case
    // WBE reads it. Lists where the member can vote keep the site's buttons and words.
    function markVotes() {
        document.querySelectorAll(".qa-q-list-item .qa-voting:not([data-wt-votes])").forEach(function (el) {
            var data = el.querySelector(".qa-netvote-count-data");
            var number = data && /^([+\-\u2212\u2013]?)\s*(\S+)$/.exec(data.textContent.trim());
            if (!number || el.querySelector(".qa-vote-buttons input:not([class*='disabled'])")) return;
            var down = number[1] && number[1] !== "+";
            el.setAttribute("data-wt-votes", (down ? "\u25BC " : "\u25B2 ") + number[2]);
            el.setAttribute("role", "img");
            el.setAttribute("aria-label", el.textContent.replace(/\s+/g, " ").trim());
        });
    }

    // Start with the current tab in sight.
    function showTab() {
        var tab = document.querySelector(".qa-nav-main nav .nav-link.active");
        var nav = tab && tab.closest("nav");
        if (!nav) return;
        var t = tab.getBoundingClientRect(), n = nav.getBoundingClientRect();
        if (t.right > n.right || t.left < n.left) nav.scrollLeft += t.left - n.left - (n.width - t.width) / 2;
    }

    function ready() {
        // Put last, so it follows the site's own style sheets.
        document.head.appendChild(style);
        markVotes();
        showTab();
    }
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", ready);
    else ready();
})();
