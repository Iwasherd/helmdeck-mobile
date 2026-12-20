// Page builder for ```widget chat blocks. Keep the CSS and CSP in sync with Helmdeck desktop
// (helmdeck: src/renderer/features/chat/widgets.js), so a widget looks the same on both.

const _widgetCsp =
    "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:";

const widgetBaseCss = r'''
:root{--bg:#0b0d10;--card:#111418;--card-2:#1a1e24;--border:#2a2f37;--text:#f2f4f7;--muted:#9aa3ae;
--accent:#3b6cf0;--accent-soft:#16244a;--ok:#36a46b;--ok-soft:#0e2418;--warn:#d4822a;--bad:#e0524f;--radius:16px;color-scheme:dark}
:root.light{--bg:#ffffff;--card:#f6f7f9;--card-2:#eceff3;--border:#d9dee5;--text:#14171c;--muted:#5d6672;
--accent:#2f5fe0;--accent-soft:#e3ebff;--ok:#1f8a52;--ok-soft:#e1f4e9;--warn:#c06d14;--bad:#c93b38;color-scheme:light}
*{box-sizing:border-box}
html,body{margin:0;background:transparent;color:var(--text);font:15px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Inter,Roboto,sans-serif}
body{padding:2px}
h1,h2,h3{margin:0 0 .5em;line-height:1.2}h1{font-size:22px}h2{font-size:18px}h3{font-size:16px}
p{margin:.4em 0}
.card{background:var(--card);border:1px solid var(--border);border-radius:var(--radius);padding:16px}
.box{border:1px solid var(--border);border-radius:12px;padding:10px 14px;background:var(--bg)}
.box.accent{border-color:var(--accent);background:var(--accent-soft)}
.box.ok{border-color:var(--ok);background:var(--ok-soft)}
.box.dashed{border-style:dashed}
.muted{color:var(--muted)}.small{font-size:13px}.center{text-align:center}.mono{font-family:ui-monospace,SFMono-Regular,Menlo,monospace}
.row{display:flex;align-items:center;justify-content:space-between;gap:12px}
.stack{display:flex;flex-direction:column;gap:10px}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px}
.grid-2{display:grid;grid-template-columns:1fr 1fr;gap:10px}
.arrow{text-align:center;color:var(--muted);line-height:1;margin:6px 0}
.metric{font-size:32px;font-weight:700;letter-spacing:-.5px}
.pill{display:inline-block;padding:3px 10px;border-radius:999px;background:var(--card-2);color:var(--muted);font-size:13px}
.btn{display:block;width:100%;border:0;border-radius:12px;padding:12px 16px;font:600 16px/1.2 inherit;cursor:pointer;background:var(--accent);color:#fff}
.btn.secondary{background:var(--text);color:var(--bg)}
.btn:active{transform:scale(.99)}
.bar{height:22px;border-radius:8px;background:var(--card-2);overflow:hidden}
.bar>span{display:block;height:100%;border-radius:8px;background:var(--accent)}
.bar>span.ok{background:var(--ok)}.bar>span.warn{background:var(--warn)}.bar>span.bad{background:var(--bad)}.bar>span.neutral{background:#64748b}
input[type=range]{width:100%;accent-color:var(--accent)}
input,select{font:inherit;color:var(--text);background:var(--bg);border:1px solid var(--border);border-radius:10px;padding:8px 10px}
table{width:100%;border-collapse:collapse}td,th{padding:8px 4px;border-bottom:1px solid var(--border);text-align:left}
hr{border:0;border-top:1px solid var(--border);margin:12px 0}
''';

/// A complete, self-contained page for one widget. The CSP blocks every network request.
String buildWidgetDocument(String source, {required bool dark}) {
  final theme = dark ? 'dark' : 'light';
  return '<!doctype html><html class="$theme"><head><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" content="$_widgetCsp">'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<style>$widgetBaseCss</style></head><body>$source</body></html>';
}
