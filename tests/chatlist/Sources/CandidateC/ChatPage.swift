import Foundation

/// The one HTML document of candidate C: its CSS and its JavaScript. Loaded
/// with `loadHTMLString(_:baseURL: nil)`. No file, no network, no outside
/// script or font.
enum ChatPage {
    static let handlerName = "stage"

    static let html = #"""
    <!DOCTYPE html>
    <html>
    <head>
    <meta charset="utf-8">
    <style>
      html, body {
        margin: 0;
        padding: 0;
        background: #ffffff;
        color: #000000;
        font: 13px -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
      }
      #spacer { width: 100%; }
      #root { padding: 0 10px 4px 10px; box-sizing: border-box; }
      .message {
        display: block;
        margin: 6px 0;
        padding: 6px 8px;
        border-radius: 8px;
        overflow-wrap: break-word;
      }
      .message.user { background: rgba(0, 122, 255, 0.18); }
      .message.assistant { background: transparent; }
      .block.paragraph {
        font: 13px -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
        margin: 4px 0;
        white-space: pre-wrap;
        overflow-wrap: break-word;
      }
      .block.code {
        font: 12px ui-monospace, SFMono-Regular, Menlo, monospace;
        background: #e6e6e6;
        color: #111111;
        padding: 6px 8px;
        border-radius: 6px;
        margin: 4px 0;
        white-space: pre-wrap;
        overflow-wrap: break-word;
      }
      .block.tool {
        font: 13px -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
        border: 1px solid rgba(0, 0, 0, 0.35);
        border-radius: 6px;
        padding: 4px 8px;
        margin: 4px 0;
        white-space: nowrap;
        overflow: hidden;
        text-overflow: ellipsis;
      }
      @media (prefers-color-scheme: dark) {
        html, body { background: #1e1e1e; color: #ffffff; }
        .message.user { background: rgba(10, 132, 255, 0.30); }
        .block.code { background: #111111; color: #f2f2f2; }
        .block.tool { border-color: rgba(255, 255, 255, 0.35); }
      }
    </style>
    </head>
    <body>
    <div id="spacer"></div>
    <div id="root"></div>
    <script>
    "use strict";
    document.designMode = "off";

    var state = {
      messages: [],
      firstRendered: 0,
      lastMessageEl: null,
      lastBlockEl: null,
      lastBlockText: null,
      frameLoop: false,
      frames: []
    };

    function viewportHeight() { return window.innerHeight || 700; }

    // Estimate a block in points. It never measures: open must not touch every
    // block of the chat.
    function estimateBlock(b) {
      if (b.kind === "tool") return 34;
      if (b.kind === "code") {
        var lines = b.text.split("\n").length;
        return lines * 16 + 14;
      }
      var lines = Math.max(1, Math.ceil(b.text.length / 90));
      return lines * 19 + 10;
    }

    function estimateMessage(m) {
      var h = 12;
      for (var i = 0; i < m.blocks.length; i++) h += estimateBlock(m.blocks[i]);
      return h;
    }

    function makeBlockEl(kind) {
      var el;
      if (kind === "code") { el = document.createElement("pre"); el.className = "block code"; }
      else if (kind === "tool") { el = document.createElement("div"); el.className = "block tool"; }
      else { el = document.createElement("p"); el.className = "block paragraph"; }
      return el;
    }

    function buildMessage(m) {
      var d = document.createElement("div");
      d.className = "message " + m.role;
      for (var i = 0; i < m.blocks.length; i++) {
        var b = m.blocks[i];
        var el = makeBlockEl(b.kind);
        el.appendChild(document.createTextNode(b.text));
        d.appendChild(el);
      }
      return d;
    }

    function rememberLast(m, msgEl) {
      state.lastMessageEl = msgEl;
      var blocks = msgEl.getElementsByClassName("block");
      if (blocks.length > 0) {
        state.lastBlockEl = blocks[blocks.length - 1];
        state.lastBlockText = state.lastBlockEl.firstChild;
      } else {
        state.lastBlockEl = null;
        state.lastBlockText = null;
      }
    }

    window.__openJson = function (json) {
      var messages = JSON.parse(json);
      var root = document.getElementById("root");
      var spacer = document.getElementById("spacer");
      while (root.firstChild) root.removeChild(root.firstChild);

      state.messages = messages;
      state.lastMessageEl = null;
      state.lastBlockEl = null;
      state.lastBlockText = null;

      // The last messages that fill ten screens or so. The rest is a spacer
      // of estimated height.
      var target = viewportHeight() * 10;
      var acc = 0;
      var start = messages.length;
      while (start > 0) {
        acc += estimateMessage(messages[start - 1]);
        start -= 1;
        if (acc >= target) break;
      }
      state.firstRendered = start;
      var before = 0;
      for (var i = 0; i < start; i++) before += estimateMessage(messages[i]);
      spacer.style.height = before + "px";

      var frag = document.createDocumentFragment();
      for (var i = start; i < messages.length; i++) {
        var el = buildMessage(messages[i]);
        frag.appendChild(el);
        rememberLast(messages[i], el);
      }
      root.appendChild(frag);

      window.scrollTo(0, document.documentElement.scrollHeight);
      startFrameLoop();
      var atBottom = window.__atBottom();
      requestAnimationFrame(function () {
        requestAnimationFrame(function () {
          window.webkit.messageHandlers.stage.postMessage({ kind: "ready" });
        });
      });
      return atBottom;
    };

    window.__applyJson = function (json) {
      var events = JSON.parse(json);
      var atBottom = window.__atBottom();
      var root = document.getElementById("root");
      for (var i = 0; i < events.length; i++) {
        var e = events[i];
        if (e.t === "m") {
          var d = document.createElement("div");
          d.className = "message " + e.role;
          root.appendChild(d);
          state.lastMessageEl = d;
          state.lastBlockEl = null;
          state.lastBlockText = null;
        } else if (e.t === "b") {
          if (!state.lastMessageEl) continue;
          var el = makeBlockEl(e.kind);
          var tn = document.createTextNode("");
          el.appendChild(tn);
          state.lastMessageEl.appendChild(el);
          state.lastBlockEl = el;
          state.lastBlockText = tn;
        } else if (e.t === "x") {
          if (!state.lastBlockText) continue;
          state.lastBlockText.appendData(e.s);
        }
      }
      if (atBottom) window.scrollTo(0, document.documentElement.scrollHeight);
      return window.__atBottom();
    };

    window.__atBottom = function () {
      var d = document.documentElement;
      return (d.scrollHeight - window.scrollY - window.innerHeight) <= 2;
    };

    window.__scrollBy = function (points) {
      window.scrollBy(0, -points);
      return window.__atBottom();
    };

    window.__select = function () {
      if (!state.lastBlockEl) return "";
      var range = document.createRange();
      range.selectNodeContents(state.lastBlockEl);
      var sel = window.getSelection();
      sel.removeAllRanges();
      sel.addRange(range);
      return sel.toString();
    };

    window.__takeFrames = function () {
      var f = state.frames;
      state.frames = [];
      return f;
    };

    window.__stopLoop = function () { state.frameLoop = false; };

    function frameTick(t) {
      if (!state.frameLoop) return;
      state.frames.push(t / 1000);
      requestAnimationFrame(frameTick);
    }

    function startFrameLoop() {
      if (state.frameLoop) return;
      state.frameLoop = true;
      requestAnimationFrame(frameTick);
    }

    // Build earlier messages when the person scrolls into the spacer, and keep
    // the view at the same content position.
    window.addEventListener("scroll", function () {
      var spacer = document.getElementById("spacer");
      var spacerH = spacer.offsetHeight;
      if (spacerH <= 0 || window.scrollY > spacerH) return;
      var need = spacerH - window.scrollY + viewportHeight();
      var newStart = state.firstRendered;
      var added = 0;
      while (newStart > 0 && added < need) {
        newStart -= 1;
        added += estimateMessage(state.messages[newStart]);
      }
      if (newStart >= state.firstRendered) return;
      var root = document.getElementById("root");
      var frag = document.createDocumentFragment();
      for (var i = newStart; i < state.firstRendered; i++) {
        frag.appendChild(buildMessage(state.messages[i]));
      }
      root.insertBefore(frag, root.firstChild);
      var before = 0;
      for (var i = 0; i < newStart; i++) before += estimateMessage(state.messages[i]);
      spacer.style.height = before + "px";
      window.scrollBy(0, added);
      state.firstRendered = newStart;
    });
    </script>
    </body>
    </html>
    """#
}
