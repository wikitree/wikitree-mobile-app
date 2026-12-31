// Injected into the wikitree.com pages the app shows in its page sheet (profiles, G2G, help pages),
// before the page draws. It changes only how the site looks on a phone; the website is untouched.
// The footer is made smaller on every page, and profiles use the full width of a phone held
// sideways; the rest is for G2G.
// It works with or without the WikiTree Browser Extension on the page.
(function () {
    if (window.__wtPages || location.hostname !== "www.wikitree.com") return;
    window.__wtPages = true;

    // Phones only (the shorter side under 600px, as in shell.js).
    var PHONE = "@media (max-width: 599px), (max-height: 599px)";
    var ITEM = "html body .qa-q-list-item ";
    var STICKY = "html.sticky-header.g2gStickyHeader body .qa-body-wrapper ";
    var UP = STICKY.replace("html", "html.wt-g2g-up");

    // The site's footer, on every page, took most of a phone's screen: a large logo, one link to a
    // line and wide margins. A small logo beside the links on a line or two, then the notices in
    // smaller text. Nothing is left out.
    var FOOTER = "html body footer#footer ";
    var footer = PHONE + " {" + [
        FOOTER + "{ padding: 14px 0 calc(14px + env(safe-area-inset-bottom, 0px)); }",
        FOOTER + ".container { max-width: none; padding: 0 12px; }",
        FOOTER + ".row { margin: 0; }",
        FOOTER + ".row > * { margin: 0 !important; padding: 0; }",
        FOOTER + ".row:first-child { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; }",
        FOOTER + ".row:first-child > :nth-child(1) { flex: 0 0 auto; width: auto; }",
        FOOTER + ".row:first-child > :nth-child(2) { flex: 1 1 0; width: auto; min-width: 0; }",
        FOOTER + ".row:first-child > :nth-child(3) { flex: 0 0 100%; }",
        FOOTER + ".row + .row { margin-top: 6px !important; }",
        FOOTER + "figure { margin: 0; line-height: 0; }",
        FOOTER + "img { max-height: 36px; width: auto; }",
        FOOTER + "ul.nav.nav--col-2 { display: flex; flex-flow: row wrap !important; column-gap: 14px; }",
        FOOTER + "ul.nav .nav-item { margin: 0; }",
        FOOTER + "ul.nav a.nav-link { font-size: .875rem; line-height: 1.3; padding: 5px 0; }",
        FOOTER + "p { font-size: .75rem; line-height: 1.4; }"
    ].join("\n") + "}";

    // Up to 980px wide the site makes <body> one screen high and lets it scroll inside the page.
    // iOS then can't find the fields below its edge, and greys out the keyboard's next-field arrow.
    // On the edit page (the one with #editform) let the page itself scroll instead. The bars that
    // stay at the top would then cover the field being typed in (a phone held sideways shows only a
    // line or so above the keyboard), so they scroll away while a field has the cursor.
    var EDIT = "html body:has(#editform) ", TYPING = "html body:has(#editform :is(input, textarea):focus) ";
    var edit = "@media (max-width: 980px) {" + [
        EDIT.trim() + " { height: auto !important; overflow: visible !important; }",
        TYPING + ":is(#banner, #banner-sticky, header, #searchBar, .tabs--wrapper) { position: relative !important; top: auto !important; }"
    ].join("\n") + "}";

    // Profiles on a phone held sideways. The site's layout (Bootstrap) keeps a page's content in a
    // column 540px wide on screens of 576 to 767px, which left wide empty margins on a phone in
    // landscape. The Ancestors tab scrolls sideways inside that column, so its tree looked cut off
    // well short of the edge of the screen. Let the content use the whole width.
    var PROFILE = "html body.profile ";
    var profile = "@media (min-width: 576px) and (max-height: 599px) {" + [
        PROFILE + ".container { max-width: none !important; }",
        // The tabs' row is 12px wider than its column on each side; at full width that made the
        // page wider than the screen.
        PROFILE + "#Tree-section .row { margin-right: 0; }"
    ].join("\n") + "}";

    // The rest is G2G's own.
    var g2g = /^\/g2g(\/|$)/.test(location.pathname);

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
        // The boxes become pills in the site's own colours: green for votes, yellow for answers.
        // No answers yet is a stronger yellow, and an answer selected is green with a tick.
        ITEM + ":is(.g2g-q-voting, .g2g-q-a-count) .box.rounded.rounded { width: auto; margin: 0; padding: 2px 9px !important; border: 0; border-radius: 999px !important; font-size: .8125rem !important; line-height: 1.4; background-color: rgb(225,240,180) !important; color: rgb(37,66,45) !important; }",
        ITEM + ".g2g-q-a-count .box.rounded.rounded { background-color: rgb(255,238,153) !important; }",
        ITEM + ".g2g-q-a-count .box.rounded.rounded:has(.qa-a-count-zero) { background-color: rgb(250,209,88) !important; }",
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
        "html body .qa-nav-main nav.nav-tabs .nav-link { flex: 0 0 auto; font-size: .875rem; padding: 6px 8px !important; margin-right: 4px; white-space: nowrap; }",
        // WBE's Sticky Header keeps the whole top of a G2G page in place (the site's header, the
        // title, page numbers and tabs), about a third of a phone's screen. Keep only the tabs:
        // the wrapper gets display: contents so that they can stay in place on their own. The
        // site's header (menu and search) comes back above them on scrolling up (see watchScroll).
        STICKY + "{ position: relative; }",
        STICKY + ".qa-header { display: contents !important; }",
        STICKY + ".qa-header > header { position: relative !important; top: auto !important; z-index: 1000; }",
        STICKY + ".qa-nav-main { position: sticky; top: var(--x-sticky-banner-height, 0px); z-index: 998; padding-top: 4px; background-color: #fff; transition: top .18s; }",
        UP + ".qa-header > header { position: sticky !important; top: var(--x-sticky-banner-height, 0px) !important; animation: wt-g2g-down .18s; }",
        UP + ".qa-nav-main { top: calc(var(--x-sticky-banner-height, 0px) + var(--wt-g2g-head, 0px)); }"
    ].join("\n") + "} @keyframes wt-g2g-down { from { transform: translateY(-100%); } }";

    var style = document.createElement("style");
    style.id = "wt-pages-style";
    style.textContent = footer + edit + profile + (g2g ? css : "");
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

    // Scrolling up a little brings the site's header back above the tabs; scrolling down puts it
    // away again. On phones the site makes <body> the part that scrolls, not the window.
    function watchScroll() {
        var root = document.documentElement, header = document.querySelector(".qa-header > header");
        if (!header) return;
        var turn = 0, last = 0;
        document.addEventListener("scroll", function (e) {
            var box = e.target === document ? document.scrollingElement : e.target;
            if (box !== root && box !== document.body) return;
            // Kept within the page, so that iOS's bounce at either end doesn't count as a turn.
            var y = Math.max(0, Math.min(box.scrollTop, box.scrollHeight - box.clientHeight));
            var up = root.classList.contains("wt-g2g-up");
            // turn: where the page last changed direction.
            if (up ? y < last : y > last) turn = y;
            last = y;
            if (!up && turn - y > 12) {
                root.style.setProperty("--wt-g2g-head", header.offsetHeight + "px");
                root.classList.add("wt-g2g-up");
                turn = y;
            } else if (up && (y - turn > 12 || y === 0)) {
                root.classList.remove("wt-g2g-up");
                turn = y;
            }
        }, { capture: true, passive: true });
    }

    function ready() {
        // Put last, so it follows the site's own style sheets.
        document.head.appendChild(style);
        if (!g2g) return;
        markVotes();
        showTab();
        watchScroll();
    }
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", ready);
    else ready();
})();
