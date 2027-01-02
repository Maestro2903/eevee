using System.Text.RegularExpressions;

namespace Eevee;

public static partial class SealedPage
{
    public const int Most = 200_000;
    public const string Rules = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; connect-src 'none'; frame-src 'none'; child-src 'none'; worker-src 'none'; object-src 'none'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'; webrtc 'block'; require-trusted-types-for 'script'; trusted-types default; sandbox allow-scripts";

    public const string Bridge = """
        (() => {
          const port = window.chrome?.webview, send = m => { try { port?.postMessage(JSON.stringify(m)) } catch {} };
          for (const n of ["RTCPeerConnection", "webkitRTCPeerConnection", "WebTransport", "WebSocket", "EventSource", "open"]) { try { Object.defineProperty(window, n, { value: undefined, configurable: false, writable: false }) } catch {} }
          const apart = Function.prototype.call.bind.bind(Function.prototype.call), lower = apart(String.prototype.toLowerCase), cut = apart(String.prototype.slice), find = apart(String.prototype.indexOf), last = apart(String.prototype.lastIndexOf), code = apart(String.prototype.charCodeAt);
          const shut = { __proto__: null, link: 1, iframe: 1, frame: 1, frameset: 1, object: 1, embed: 1, base: 1, meta: 1, portal: 1, fencedframe: 1 };
          const plain = n => { const l = lower(n); return cut(l, last(l, ":") + 1) };
          const named = n => { const s = `${n}`; return shut[plain(s)] ? "x-" + plain(s) : s };
          const clean = all => {
            const s = `${all}`;
            let out = "", at = 0;
            for (;;) {
              const open = find(s, "<", at);
              if (open < 0) return out + cut(s, at);
              const from = code(s, open + 1) === 47 ? open + 2 : open + 1;
              let end = from;
              for (let c = code(s, end); c === c && c > 32 && c !== 47 && c !== 62 && c !== 60; c = code(s, end)) end++;
              const name = cut(s, from, end);
              out += cut(s, at, from) + (shut[plain(name)] ? "x-" + plain(name) : name);
              at = end;
            }
          };
          const fix = (o, k, value) => { try { Object.defineProperty(o, k, { value, configurable: false, writable: false }) } catch {} };
          for (const o of [Element, ShadowRoot, Document, DocumentFragment, Range]) for (const at of [o, o.prototype]) for (const k of Object.getOwnPropertyNames(at)) if (/html/i.test(k) && !["innerHTML", "outerHTML", "insertAdjacentHTML"].includes(k)) fix(at, k, undefined);
          window.trustedTypes?.createPolicy("default", { createHTML: clean, createScript: s => s, createScriptURL: () => null });
          const D = Document.prototype, one = apart(D.createElement), other = apart(D.createElementNS);
          fix(D, "createElement", function createElement(n) { return one(this, named(n)) });
          fix(D, "createElementNS", function createElementNS(s, n) { return other(this, s, named(n)) });
          fix(D, "write", undefined);
          fix(D, "writeln", undefined);
          fix(DOMImplementation.prototype, "createDocument", undefined);
          fix(CustomElementRegistry.prototype, "define", undefined);
          for (const n of ["DOMParser", "XSLTProcessor", "Sanitizer"]) fix(window, n, undefined);
          if (window.top !== window) return;
          Object.defineProperty(window, "eevee", { value: Object.freeze({ ask: t => send({ ask: String(t).slice(0, 400) }) }) });
          addEventListener("wheel", e => { if (!e.ctrlKey) send({ wheel: e.deltaY * (e.deltaMode === 1 ? 32 : 1) }) }, { passive: true });
          addEventListener("error", e => send({ error: `${e.message || "error"}${e.lineno ? " (line " + e.lineno + ")" : ""}` }));
          addEventListener("unhandledrejection", e => send({ error: String(e.reason).slice(0, 300) }));
          const begin = () => {
            const card = document.getElementById("card");
            if (!card) return setTimeout(begin, 20);
            const tell = () => send({ height: Math.ceil(card.getBoundingClientRect().height) });
            new ResizeObserver(tell).observe(card);
            tell();
          };
          begin();
        })();
        """;

    public const string Look = """
        :root{color-scheme:light dark;--text:#211F26;--muted:#65636D;--page:#FEFDFF;--soft:rgba(33,31,38,.055);--line:rgba(33,31,38,.13);--marker:#6E4FC6;--on-marker:#FFFFFF;--good:#2A7F9E;--bad:#B3316B;--c1:#6E4FC6;--c2:#2A9BC9;--c3:#C2408F;--c4:#4A6FD8;--c5:#B98A00;--c6:#8E8C99;}
        @media (prefers-color-scheme:dark){:root{--text:#EEEEF0;--muted:#B5B2BC;--page:#121116;--soft:rgba(255,255,255,.07);--line:rgba(255,255,255,.15);--marker:#CDB4F2;--on-marker:#1A1326;--good:#6FC3E2;--bad:#EE8DBA;--c1:#8B68E6;--c2:#38A8DE;--c3:#D9569B;--c4:#4C78E8;--c5:#B39128;--c6:#8E8C99;}}
        *{box-sizing:border-box}html,body{margin:0;background:transparent;color:var(--text);font:400 15px/1.5 system-ui,sans-serif;-webkit-text-size-adjust:100%;overflow-x:hidden}
        #card{padding:10px 16px 16px;overflow-wrap:anywhere}#card>*:first-child{margin-top:0}#card>*:last-child{margin-bottom:0}
        h1,h2,h3{font-weight:600;line-height:1.3;margin:16px 0 8px}h1{font-size:19px}h2{font-size:17px}h3{font-size:15px}p{margin:8px 0}small,.small{font-size:13px;color:var(--muted)}
        svg{max-width:100%;height:auto;display:block}svg text{fill:var(--text);font:400 13px system-ui}canvas{max-width:100%}
        button,select,input,textarea{font:inherit;color:var(--text)}
        button{min-height:40px;padding:8px 16px;border:0;border-radius:20px;background:var(--soft);font-weight:500;cursor:pointer}button:active{opacity:.7}button.main{background:var(--marker);color:var(--on-marker)}button:disabled{opacity:.4}
        input[type=text],input[type=number],input[type=search],input:not([type]),select,textarea{min-height:40px;padding:8px 12px;border:0;border-radius:12px;background:var(--soft);max-width:100%;appearance:none}
        input[type=range],input[type=checkbox],input[type=radio],progress{accent-color:var(--marker)}input[type=range]{width:100%;min-height:32px}
        :focus-visible{outline:2px solid var(--marker);outline-offset:2px}
        table{border-collapse:collapse;width:100%}th{text-align:left;font-weight:500;font-size:13px;color:var(--muted)}th,td{padding:8px 12px 8px 0;border-bottom:1px solid var(--line)}tr:last-child td{border-bottom:0}
        @media (prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
        """;

    [GeneratedRegex(@"<(/?)(?:[\w.-]+:)?(link|iframe|frame|frameset|object|embed|base|meta|portal|fencedframe)(?=[\s/>]|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)] private static partial Regex Shut();
    public static string Clean(string html) => Shut().Replace(html, "<$1x-$2");
    public static string Page(string html) => $"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><style>{Look}</style></head><body><div id=\"card\">{Clean(html)}</div></body></html>";

    [GeneratedRegex(@"^[\w-]{11}$", RegexOptions.ECMAScript)] private static partial Regex Code();
    public static bool IsVideo(string code) => Code().IsMatch(code) && code.Length == 11;
}
