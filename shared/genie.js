// Opens Genie (the WikiTree Browser Extension's assistant) on a wikitree.com page in one of the
// app's page sheets, for "Ask Genie" on the start screen. The app runs this file when the page
// has loaded, then calls __wtAskGenie with the question typed on the start screen ("" just opens
// Genie). It answers with a short note of how it went, which the app logs; the note is also kept
// in window.__wtGenieNote.
//
// Genie fills the whole page here, rather than floating over the profile as it does on a computer:
// the page is only there because Genie lives on wikitree.com pages, and its profile is what Genie
// is about. When Genie is closed (its ×), the page goes to GENIE_CLOSED_URL, which the app catches
// and closes the sheet. Options: { help: "examples" } opens Genie's "What can I type?" list too,
// { help: "ai" } its "Turn on AI in Genie" (how to get an AI key and add it).
//
// WBE loads Genie lazily, the first time its Genie button is tapped. If the page has that button,
// it is tapped; if not, wbe-genie.js is loaded the way WBE does it (on iPhone the script's src
// goes through WBE's `file` host call, see Wbe.swift) and Genie is opened directly.
(function () {
  if (window.__wtAskGenie) return;

  var GENIE_CLOSED_URL = "wikitree-app:genie-closed";

  // Genie full screen: the same window, pinned to the page's edges, over everything but WBE's own
  // later windows (a chart Genie draws opens over it, as on a computer).
  function fullScreen() {
    var root = document.documentElement;
    if (root.classList.contains("wt-genie-full")) return;
    root.classList.add("wt-genie-full");
    var style = document.createElement("style");
    style.id = "wt-genie-full-style";
    style.textContent =
      "html.wt-genie-full, html.wt-genie-full body { overflow: hidden !important; }\n" +
      "html.wt-genie-full #wbe-chat-popup { position: fixed !important; inset: 0 !important;" +
      " width: auto !important; height: auto !important; min-width: 0 !important; min-height: 0 !important;" +
      " max-width: none !important; max-height: none !important; margin: 0 !important; border: 0 !important;" +
      " border-radius: 0 !important; box-shadow: none !important; transform: none !important; resize: none !important; }\n" +
      // (the header can't drag the window about any more)
      "html.wt-genie-full #wbe-chat-popup .chat-popup-header { cursor: default !important; }\n" +
      // On a tablet the windows Genie opens over itself (a chart, its results table, a biography)
      // fill the screen too, still stacked over Genie as WBE layers them; their own × closes them.
      // (On a phone WBE already makes them fill the screen.) Their size button has nothing to do then.
      " @media (min-width: 600px) and (min-height: 600px) {" +
      " html.wt-genie-full .chat-popup:not(#wbe-chat-popup), html.wt-genie-full .chat-results-popup { position: fixed !important; inset: 0 !important;" +
      " left: 0 !important; top: 0 !important; width: auto !important; height: auto !important;" +
      " min-width: 0 !important; min-height: 0 !important; max-width: none !important; max-height: none !important;" +
      " margin: 0 !important; border: 0 !important; border-radius: 0 !important; box-shadow: none !important;" +
      " transform: none !important; resize: none !important; }\n" +
      " html.wt-genie-full .chat-popup:not(#wbe-chat-popup) .chat-popup-header, html.wt-genie-full .chat-results-popup .chat-popup-header { cursor: default !important; }\n" +
      " html.wt-genie-full .chat-popup:not(#wbe-chat-popup) .wbe-chart-size { display: none !important; } }\n";
    (document.head || document.documentElement).appendChild(style);
  }

  // Closing Genie (its ×, or Esc on a keyboard) takes the page away too: tell the app.
  function watchForClose() {
    var popup = document.getElementById("wbe-chat-popup");
    if (!popup || window.__wtGenieWatching) return;
    window.__wtGenieWatching = true;
    new MutationObserver(function (changes, observer) {
      if (document.getElementById("wbe-chat-popup")) return;
      observer.disconnect();
      window.__wtGenieWatching = false;
      window.__wtGenieClosed = true;
      log("closed");
      location.href = GENIE_CLOSED_URL;
    }).observe(popup.parentNode || document.body, { childList: true });
  }

  var log = function (note) {
    try { console.log("WikiTree app, Genie: " + note); } catch (e) {}
    window.__wtGenieNote = note;
    return note;
  };

  // Wait for test() to give something, for up to ms milliseconds.
  function waitFor(test, ms, what) {
    return new Promise(function (resolve, reject) {
      var start = Date.now();
      (function check() {
        var found;
        try { found = test(); } catch (e) {}
        if (found) return resolve(found);
        if (Date.now() - start > ms) return reject(new Error("timed out waiting for " + what));
        setTimeout(check, 150);
      })();
    });
  }

  function popupInput() {
    var popup = document.getElementById("wbe-chat-popup");
    var input = document.getElementById("wbe-chat-input");
    if (!popup || !input) return null;
    var style = getComputedStyle(popup);
    return style.display !== "none" && style.visibility !== "hidden" ? input : null;
  }

  function genieButton() {
    return document.getElementById("wbe-chat-button") || document.getElementById("wbe-genie-button") ||
      document.querySelector(".wbe-genie-bar-button");
  }

  function loadGenie() {
    if (window.__wbeGenie) return Promise.resolve(window.__wbeGenie);
    return waitFor(function () {
      return window.chrome && chrome.runtime && chrome.runtime.getURL;
    }, 15000, "WBE").then(function () {
      if (window.__wbeGenie) return window.__wbeGenie;
      return new Promise(function (resolve, reject) {
        var s = document.createElement("script");
        s.src = chrome.runtime.getURL("wbe-genie.js");
        s.onload = function () {
          window.__wbeGenie ? resolve(window.__wbeGenie) : reject(new Error("wbe-genie.js ran, but Genie didn't start"));
        };
        s.onerror = function () { s.remove(); reject(new Error("wbe-genie.js couldn't be loaded")); };
        (document.head || document.documentElement).appendChild(s);
      });
    });
  }

  // Open Genie: WBE's own button if the page has one (it may take a moment to appear), else directly.
  function openGenie() {
    if (popupInput()) return Promise.resolve("already open");
    return waitFor(genieButton, 4000, "the Genie button").then(function (button) {
      button.click();
      return "button";
    }, function () {
      return loadGenie().then(function (g) {
        g.openChatPopup();
        return "direct";
      });
    });
  }

  // The app may call again when the page loads again (a redirect, or a reload that dropped the
  // first call); a page asks only once.
  var asking = null;
  window.__wtAskGenie = function (question, options) {
    if (asking) return asking;
    options = options || {};
    var how;
    fullScreen();
    return asking = openGenie().then(function (h) {
      how = h;
      return waitFor(popupInput, 20000, "Genie's window (opened by " + h + ")");
    }).then(function (input) {
      watchForClose();
      question = String(question || "").trim();
      if (options.help === "ai") {
        // Genie's own "Turn on AI in Genie": its AI switch shows it when there's no key (with a
        // key the switch would turn AI off, so then it's left alone). The switch is set up a
        // moment after the window opens.
        return waitFor(function () {
          var toggle = document.getElementById("wbe-genie-ai-toggle");
          return toggle && !toggle.hidden && /chat-ai-(nokey|on|off)/.test(toggle.className) && toggle;
        }, 5000, "Genie's AI switch").then(function (toggle) {
          if (!toggle.classList.contains("chat-ai-nokey")) return log("opened, AI key already set (" + how + ")");
          toggle.click();
          return log("opened with AI help (" + how + ")");
        }, function () {
          return log("opened, AI switch not found (" + how + ")");
        });
      }
      if (options.help) {
        // Genie's own "What can I type?" list.
        var help = document.querySelector("#wbe-chat-popup .chat-help-button");
        if (help) {
          help.click();
          return log("opened with help (" + how + ")");
        }
      }
      if (!question) {
        input.focus();
        return log("opened (" + how + ")");
      }
      input.value = question;
      input.dispatchEvent(new Event("input", { bubbles: true }));
      var send = document.getElementById("wbe-chat-send");
      if (send && !send.disabled) {
        send.click();
        return log("asked (" + how + ")");
      }
      input.focus();
      return log("question typed, Send not ready (" + how + ")");
    }).catch(function (e) {
      // (the page shows as it is, so the member isn't left with nothing)
      document.documentElement.classList.remove("wt-genie-full");
      return log("failed: " + (e && e.message || e));
    });
  };
})();
