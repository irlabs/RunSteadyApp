"""Builds the PDF of the golden set: python3 build.py  (needs Swift for the app's rules and Google Chrome for the PDF)."""
import html, subprocess, sys
from check import *
from scenarios import DECIDED, GROUPS, LIMITS, QUESTIONS

OUT = HERE / "golden-set-2026-12-23.pdf"
problems, count = check()
if problems: sys.exit("\n".join(problems))
e = html.escape
def mmss(x): return f"{int(x)}" if x == int(x) else f"{int(x)}:{round(x%1*60):02d}"
def name(c): w, r = split(c); return f"Week&nbsp;{w} {ROLE[r]}"
def shape(rs):
    if len(rs) == 1: return f"{mmss(rs[0])} min non-stop"
    return f"{len(rs)} × {mmss(rs[0])} min" if len(set(rs)) == 1 else "-".join(map(mmss, rs)) + " min"
def answer(a, forced=False):
    if "/" in a:
        o, k = a.split("/"); return f'Card offers <b>{name(o)}</b><div class="sub">Keep mine: {answer(k)}</div>'
    if ">" in a:
        o, k = a.split(">"); return f'<b>{name(o)}</b>, optional<div class="sub">After 3 days: {name(k)}</div>'
    return f"<b>{name(a)}</b>" + (" <span class='sub'>not optional</span>" if forced else "")
def pct(x): return f"{int(x*100+.5)}&nbsp;%"

order, first_seen = {}, {}
for g in GROUPS:
    for sc in g["items"]:
        if sc["q"]: order.setdefault(sc["q"], len(order)+1); first_seen.setdefault(sc["q"], []).append(sc["n"])
for k in ("base", "third"): order[k] = len(order)+1; first_seen[k] = []

def on(letter, k): return " on" if letter == DECIDED[k] else ""
def tag(sc, text):
    return f'<span class="chip {sc["mark"]}">{text[sc["mark"]]}</span>' if sc["mark"] else ""
CHIP = dict(changed="changed after your comments", new="added after your comments")

def question(k):
    t, q, opts, shown, pick, why = QUESTIONS[k]
    rows = "".join(f'<li><span class="box{on(l, k)}"></span><b>{l}</b> {e(x)}{" <em>decided</em>" if l == DECIDED[k] else ""}</li>' for l, x in opts)
    return f'<div class="q"><div class="qt">Question {order[k]} · {e(t)}</div><p>{e(q)}</p><ul>{rows}</ul></div>'

COMMENT = '<div class="comment"><span class="box"></span>Right <span class="box"></span>Change: <span class="line"></span></div>'

def runcell(st, scored=False):
    if st["kind"] == "look": return f'<i>{e(st["note"] or "Opens the app, no run")}</i>'
    if st["kind"] == "late": return "<i>Does the check-in now: all fine</i>"
    rs, plan = did(st), runs_of(st["code"]); w, r = split(st["code"])
    t = f"<b>{name(st['code'])}</b>"
    if st["own"]: t = f"<b>Own run</b>, {'2 × 4 min, exercises, 2 × 4 min' if st['own']=='mix' else shape(rs)}<div class='sub'>Plan had {name(st['code'])}, {shape(plan)}"
    elif st["runs"] is None: t += f"<div class='sub'>{shape(plan)}, as planned"
    else: t += f"<div class='sub'>Planned {shape(plan)}, ran {shape(rs)}"
    if st["own"] or st["runs"]:
        a, b = facts(rs, plan)
        t += f"<br>{mmss(sum(rs))} of {mmss(sum(plan))} min ({pct(a)}), longest {mmss(max(rs))} of {mmss(max(plan))} ({pct(b)})"
        if strong(rs, w) and r != "E": t += f"<br><span class='strong'>As much as {name(step(w+1))}</span>"
    t += "</div>"
    notes = []
    if not st["checked"]: notes.append("No check-in")
    if st["feel"] == "tough": notes.append("Tough")
    if st["c"] > 1 or scored: notes.append(f"Complaints {st['c']}")
    if st["walk"]: notes.append(f"Every walk {mmss(st['walk']/60)} min longer, “Needed the rest”")
    if st["note"]: notes.append(st["note"])
    if notes: t += "<div class='note'>" + " · ".join(map(e, notes)) + "</div>"
    return t

seen = set()
def card(sc):
    rows, prev, forced = "", None, False
    for st in sc["steps"]:
        h = "" if prev is None or st["kind"] != "run" else ""
        a = answer(st["expect"], st["expect"].endswith("E") and "/" not in st["expect"] and (sc["n"] == "10" or sc["injury"] or any(x.get("c",1) >= 3 for x in sc["steps"])))
        if st["today"] != st["expect"]: a += f'<div class="today">Today: {answer(st["today"]).replace("<b>","").replace("</b>","")}</div>' if not st["today"].count("H") else '<div class="today">Today: card offers a half step</div>'
        if st.get("tap"): a += f'<div class="tap">Taps {"Use this" if st["tap"]=="use" else "Keep mine"}</div>'
        rows += f'<tr><td class="day">Day {st["day"]}</td><td>{runcell(st, sc["injury"])}</td><td class="arrow">→</td><td class="ans">{a}</td></tr>'
    q = ""
    if sc["q"]:
        q = question(sc["q"]) if sc["q"] not in seen else f'<div class="qref">See question {order[sc["q"]]}</div>'
        seen.add(sc["q"])
    start = '<p class="start">Starts with an open injury note.</p>' if sc["injury"] else ""
    return f'''<div class="keep"><section class="card"><h3><span class="n">{sc["n"]}</span>{e(sc["title"])}{tag(sc, CHIP)}</h3>{start}
<table class="steps">{rows}</table><p class="why">{e(sc["why"])}</p>{COMMENT}</section>{q}</div>'''

def small(g):
    gap = g["table"] == "gap"; rows = ""
    for sc in g["items"]:
        r, st = sc["steps"][0], sc["steps"][-1]
        x = " · Tough" if r["feel"] == "tough" else " · no check-in" if not r["checked"] else ""
        mid = (f"{st['day']} days" if st["hour"] == 7 else "5 days, 21 hours") if gap else str(r["c"])
        same = st["today"] == st["expect"]
        rows += (f'<tr><td class="num">{sc["n"]}</td><td>{name(r["code"])}{x}</td><td class="mid">{mid}</td><td>{answer(st["expect"])}</td>'
                 f'<td>{"same" if same else "<span class=today>" + answer(st["today"]).replace("<b>","").replace("</b>","") + "</span>"}</td><td class="sub">{e(sc["why"])}{" " + tag(sc, CHIP | dict(changed="changed"))}</td><td><span class="box"></span></td><td class="blank"></td></tr>')
    return f'<table class="grid"><thead><tr><th></th><th>{"Last run" if gap else "Run"}</th><th>{"Days since" if gap else "Score"}</th><th>Next session</th><th>Today</th><th>Why</th><th>Right</th><th>Change</th></tr></thead>{rows}</table>'

body = ""
for g in GROUPS:
    body += f'<h2><span>{g["key"]}</span>{e(g["title"])}</h2><p class="intro">{e(g["intro"])}</p>'
    body += small(g) if g.get("table") else "".join(map(card, g["items"]))
rows = "".join(f'<tr><td class="num">{count+i+1}</td><td>{e(a)}</td><td><b>{e(b)}</b></td><td class="sub">{e(c)}</td><td><span class="box"></span></td><td class="blank"></td></tr>' for i, (a, b, c) in enumerate(LIMITS))
first_seen["base"], first_seen["third"] = [f"{count+1} to {count+5}"], [count+3]
body += f'''<h2><span>J</span>Hard limits</h2><p class="intro">What a coach proposal may do at slider step 4 (Middle), from CI4. Nothing in the app does this yet. Skip ahead has to pass it too. It never goes past the longest-run limit. Runners who skip every Easy do go past the weekly limit from week 3 on: how to count a week is settled with CI4.</p>
<table class="grid"><thead><tr><th></th><th>Proposal</th><th>Result</th><th>Why</th><th>Right</th><th>Change</th></tr></thead>{rows}</table>{question("base")}{question("third")}'''

def cell(w, r):
    c = f"{w}{r}"; rs = runs_of(c); ws = [x[1] for x in PLAN[w-1][r]][:-1]
    walk = "" if not ws else " / " + (mmss(ws[0]) if len(set(ws)) == 1 else "-".join(map(mmss, ws)))
    label = {"T": "Test: ", "G": "Goal: "}.get(r, "")
    s = f"{len(rs)} × {mmss(rs[0])}" if len(rs) > 1 and len(set(rs)) == 1 else "-".join(map(mmss, rs))
    return f'<td>{label}{s}{walk}</td><td class="tot">{mmss(sum(rs))} · {mmss(max(rs))}</td>'
plan = "".join(f'<tr><td class="num">{w}</td>' + (cell(w,"S") if w < 10 else '<td class="sub">none</td><td></td>') + cell(w, "T" if w == 6 else "X") + cell(w,"E") + "</tr>" for w in range(1, 11)) + '<tr><td></td><td class="sub" colspan="6">Week 10 ends with the goal run: 30 minutes non-stop.</td></tr>'
qlist = "".join(f'<tr><td class="num">{n}</td><td>{e(QUESTIONS[k][0])}</td><td class="sub">Scenario {", ".join(map(str, first_seen[k]))}</td><td><b>{DECIDED[k]}</b> {e(dict(QUESTIONS[k][2])[DECIDED[k]])}</td></tr>' for k, n in order.items())
def marked(m): return ", ".join(sc["n"] for g in GROUPS for sc in g["items"] if sc["mark"] == m)
items = sum(len(g["items"]) for g in GROUPS)
total = items + len(LIMITS)
changed = sum(any(st["today"] != st["expect"] for st in sc["steps"]) for g in GROUPS for sc in g["items"])

css = """
@page{size:A4;margin:15mm 15mm 16mm;@bottom-left{content:"Run Steady · golden set (CI10)";font:8pt -apple-system,Helvetica;color:#7a7f7c}@bottom-right{content:counter(page) " / " counter(pages);font:8pt -apple-system,Helvetica;color:#7a7f7c}}
*{box-sizing:border-box}body{font:9.6pt/1.42 -apple-system,"Helvetica Neue",Helvetica,sans-serif;color:#1d2422;margin:0;-webkit-print-color-adjust:exact}
h1{font-size:23pt;line-height:1.15;margin:0 0 2mm;letter-spacing:-.3pt}h2{font-size:15pt;margin:9mm 0 1mm;break-after:avoid;border-top:1.2pt solid #1d2422;padding-top:3mm}h2 span{color:#1f6f5c;margin-right:3mm}
p{margin:0 0 2mm}.lead{font-size:11pt;color:#444b48;margin-bottom:5mm;max-width:160mm}.intro{color:#444b48;margin-bottom:4mm;break-after:avoid;max-width:165mm}
h4{font-size:11pt;margin:6mm 0 1.5mm;break-after:avoid}ol,ul{margin:0;padding-left:5mm}li{margin-bottom:1mm}
table{border-collapse:collapse;width:100%}th{text-align:left;font-weight:500;font-size:8pt;color:#6b726f;padding:0 2mm 1mm 0;border-bottom:.6pt solid #b9bfbc}td{vertical-align:top;padding:1.1mm 2mm 1.5mm 0;border-bottom:.4pt solid #dfe3e1}
tr{break-inside:avoid}thead{display:table-header-group}
.card{break-inside:avoid;border:.6pt solid #cfd5d2;border-radius:2mm;padding:2.6mm 4mm 2.4mm;margin:0 0 3.2mm}
h3{font-size:11.3pt;margin:0 0 1mm;display:flex;align-items:center;gap:2.5mm}.n{background:#1d2422;color:#fff;border-radius:1.2mm;font-size:10pt;min-width:8mm;text-align:center;padding:.4mm 1.6mm}
.chip{margin-left:auto;font-size:8pt;font-weight:500;color:#8a4b00;background:#fcefdc;border-radius:1mm;padding:.4mm 2mm}
.chip.new{color:#1f6f5c;background:#e0f0eb}li .chip,td .chip{margin-left:0;white-space:nowrap}.box.on{background:#1f6f5c}
.day{width:14mm;white-space:nowrap;color:#6b726f}.ans{width:60mm}.arrow{width:7mm;color:#6b726f}.ans .sub .sub{font-size:inherit}.keep{break-inside:avoid}.steps b,.grid b,.grid .today{white-space:nowrap}.steps tr:last-child td{border-bottom:0}
.sub{color:#5f6663;font-size:8.6pt;font-weight:400}.strong{color:#1f6f5c;font-weight:600}.note{font-weight:600;font-size:8.8pt;margin-top:.4mm}.today{color:#8a4b00;font-size:8.6pt}.today .sub{color:inherit}.tap{font-size:8.8pt;font-weight:600;color:#1f6f5c}
.why{border-top:.4pt solid #dfe3e1;padding-top:1.4mm;margin:0 0 .6mm}.start{font-weight:600}
.comment{display:flex;align-items:flex-end;gap:2mm;font-size:8.8pt;color:#444b48;height:6mm}.line{flex:1;border-bottom:.5pt dotted #7a7f7c}
.box{display:inline-block;width:3.4mm;height:3.4mm;border:.8pt solid #1d2422;border-radius:.6mm;vertical-align:-.5mm;margin-right:1mm;flex:none}.comment .box{align-self:flex-end;margin-bottom:.6mm;margin-right:0}
.q{break-inside:avoid;background:#e9f3f0;border-radius:2mm;padding:3.2mm 4mm;margin:0 0 4mm}.card+.q{margin-top:-2mm;break-before:avoid}.qt{font-weight:700;color:#1f6f5c;margin-bottom:1mm}.q ul{list-style:none;padding:0}.q em{color:#5f6663;font-size:8.6pt}.pick{margin:1.5mm 0 0}.qref{margin:-2mm 0 4mm;color:#1f6f5c;font-weight:600;font-size:9pt;padding-left:4mm;break-before:avoid}
.num{font-weight:700;width:9mm}.mid{white-space:nowrap}.grid{margin-bottom:5mm}.grid td{font-size:9pt}.grid .blank{width:26mm}.blank{border-bottom:.5pt dotted #7a7f7c}.plan td{padding:1mm 2mm 1mm 0;font-size:9pt;white-space:nowrap}.tot{color:#6b726f}
.pb{break-before:page}
"""
doc = f"""<!doctype html><html lang="en"><meta charset="utf-8"><title>Golden set: is this the right next session?</title><style>{css}</style><body>
<h1>Golden set, after your comments</h1>
<p class="lead">{total} scenarios for the simpler rules of Phase RF. 1 to {count} are tests now, with the lettered ones added after your comments; {count+1} to {count+len(LIMITS)} become tests with CI4.</p>
<ul><li><span class="chip changed">changed after your comments</span> Scenarios {marked("changed")}, and {count+3}.</li>
<li><span class="chip new">added after your comments</span> Scenarios {marked("new")}.</li>
<li>Left is what the runner does, right (→) the next session. Where nothing is noted, the run felt fine, without complaints (score 1), and runs are at 07:00.</li>
<li><span class="today">Today</span> is what the app's current rules answer, only where that differs: {changed} of the {items}.</li>
<li>Percentages are of the planned running minutes and the longest run. Warm-up, walks, cool-down and exercises don't count.</li></ul>
<h4>Your {len(order)} answers</h4>
<table><tr><th></th><th>Question</th><th>Where</th><th>Decided</th></tr>{qlist}</table>
<div class="pb"></div><h4 style="margin-top:0">The plan, to look things up</h4>
<p class="sub">Minutes: runs / walks. Grey: total running · longest run.</p>
<table class="plan"><tr><th>Week</th><th>Settle</th><th></th><th>Stretch</th><th></th><th>Easy (optional)</th><th></th></tr>{plan}</table>
{body}
<h4>What I assumed</h4><ul><li>“After 3 months” is 90 days.</li><li>Week 1: “7 of 8” is a limit of 87.5 % instead of 90 %, for its Settle, Stretch and Easy.</li><li>An injury note opened by a score of 4 or more closes like one from the runner's words: at once on a 1, else on the second run in a row of 2 or less.</li><li>The goal run still has to be run whole; 90 % is for the test.</li><li>After 6 days “the previous session” is the Settle or Stretch before the one that was next, as today.</li></ul>
</body></html>"""
tmp = HERE.parent.parent / "build/golden-set.html"; tmp.write_text(doc)
subprocess.run(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless", "--disable-gpu", "--no-pdf-header-footer", f"--print-to-pdf={OUT}", tmp.as_uri()], check=True, capture_output=True)
print(OUT, total, "scenarios,", changed, "changed")
