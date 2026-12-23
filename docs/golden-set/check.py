"""Checks the handwritten answers against a small model of the Phase RF rules, asks the app's rules the same, and writes
the scenarios to the golden set `swift test` runs (GoldenSetTests), with `today` where the app's rules still differ."""
import json, os, pathlib, subprocess, tempfile
from scenarios import GROUPS

HERE = pathlib.Path(__file__).resolve().parent
KIT = HERE.parent.parent / "RunSteadyKit"
GOLDEN = KIT / "Tests/RunSteadyKitTests/golden-set.json"
def ev(n, r, w): return [(r, w)] * n
def lad(rs, ws): return [(r, ws[min(i, len(ws) - 1)]) for i, r in enumerate(rs)]
PLAN = [
 dict(S=ev(8,1,2), X=lad([1,1,2,1,1,2,1,2],[2]), E=ev(6,1,2)),
 dict(S=ev(6,2,2), X=lad([2,3,3,3,3],[2,3]), E=ev(8,1,2)),
 dict(S=ev(4,3,3), X=ev(6,3,2), E=ev(6,2,2)),
 dict(S=ev(4,4,3), X=ev(4,5,3), E=ev(5,3,2)),
 dict(S=ev(4,6,3), X=lad([6,10,6,6],[2,3,2]), E=ev(4,4,2)),
 dict(S=ev(4,7,2), T=[(15,0)], E=ev(4,5,2)),
 dict(S=ev(3,10,2), X=lad([15,10,5],[2]), E=ev(3,7,2)),
 dict(S=ev(2,15,3), X=lad([18,12],[3]), E=ev(3,8,2)),
 dict(S=lad([18,12],[2]), X=lad([20,12],[2]), E=ev(3,8,2)),
 dict(X=lad([25,7],[2]), E=ev(2,10,2), G=[(30,0)]),
]
ROLE = dict(S="Settle", X="Stretch", E="Easy", T="Test", G="Goal run")
def split(c): return int(c[:-1]), c[-1]
def runs_of(c): w, r = split(c); return [x[0] for x in PLAN[w-1][r]]
def slot(c): w, r = split(c); return list(PLAN[w-1]).index(r) + 1
def first(w): return f"{w}{next(iter(PLAN[w-1]))}"
def step(w): return f"{w}{'T' if w == 6 else 'X'}"
def after_easy(w): return "10G" if w == 10 else first(w + 1)
def previous(c):
    w, r = split(c)
    before = [x for x in list(PLAN[w-1])[:slot(c)-1] if x != "E"]
    return f"{w}{before[-1]}" if before else (step(w-1) if w > 1 else None)
def skip_to(w): return {5: "6T", 8: "10X", 9: "10G"}.get(w) or f"{w+2}S"
def own_runs(o):
    if o == "mix": return [4]*4
    return [o[1]]*o[0] if isinstance(o, tuple) else list(o)
def did(st): return st["runs"] or (own_runs(st["own"]) if st["own"] else runs_of(st["code"]))
def hrs(st): return st["day"] * 24 + st["hour"]
def facts(runs, target): return sum(runs)/sum(target), max(runs)/max(target)
def after_three(w, r): return f"{w}S" if w < 10 else "10X" if r == "G" else "9X"   # week 10 has no Settle
def strong(runs, w): return w < 10 and min(facts(runs, runs_of(step(w+1)))) >= 1

class Model:
    def __init__(self, sc):
        first_code = sc["steps"][0]["code"]
        self.next, self.retry, self.ease, self.back, self.ahead = first_code, None, None, 0, 0
        self.last = None if first_code == "1S" else prior(first_code)[1]
        self.moved, self.injury, self.good, self.pending = True, sc["injury"], 0, None
    def result(self, now):
        if self.pending:                                   # no check-in: only gaps move it
            code, days = self.pending["code"], int((now - self.last + 4)//24)
            return self.back_weeks(code, days) if days >= 12 else code
        nxt, opt = self.next, None
        if self.last is None: return nxt
        if self.ease is not None:
            opt = self.retry or after_easy(split(nxt)[0])
            if now >= self.ease + 76: nxt, opt, self.moved = opt, None, True
        days = int((now - self.last + 4)//24)
        if days >= 12: return self.back_weeks(nxt, days)
        if days >= 6 and self.moved and previous(nxt): return previous(nxt)
        return f"{nxt}>{opt}" if opt else nxt
    def back_weeks(self, c, days): return first(max(1, split(c)[0] - days//12))
    def go(self, nxt, moved=True, ease=None, retry=None): self.next, self.moved, self.ease, self.retry = nxt, moved, ease, retry
    def judge(self, st, prev, now):
        code, start, runs, c = st["code"], hrs(st), did(st), st["c"]
        w, r = split(code)
        if c >= 4: self.injury, self.good = True, 0          # 3 only follows the table
        elif c == 3: self.good = 0
        elif self.injury:                                    # 1 closes the note, 2 the second time in a row
            self.good += 1
            if c == 1 or self.good >= 2: self.injury = False
        rested = prev is None or start - prev >= 44
        tough = st["feel"] == "tough" or not st["comfy"]
        if c >= 3: self.back = self.ahead = 0
        if c >= 4:
            back = (r != "E" or bool(st["own"])) + (c >= 5)
            return self.go("1S" if c >= 7 else f"{max(1, w-back)}E", False)
        if c == 3: return self.go(code, False, retry=self.retry) if r == "E" else self.go(after_three(w, r), False)
        total, longest = facts(runs, runs_of(code))
        enough = min(total, longest) >= (.875 if w == 1 else .9)
        if r == "E":
            if enough and not tough and not self.injury: return self.go(self.retry or after_easy(w))
            return None if st["own"] else self.go(code, False, retry=self.retry)
        ok = strong(runs, w) and not tough and rested and not self.injury
        if r == "G": enough = st["passed"]
        elif r == "T": enough = st["passed"] or (enough and not st["paused"])
        else: enough = (enough or ok) and not tough
        done = enough and rested and not self.injury
        if st["own"] and not done: return                    # a smaller own run changes nothing
        self.back = self.back + 1 if total < 2/3 and longest < 2/3 else 0
        self.ahead = self.ahead + 1 if ok else 0
        if done and r == "S": self.go(step(w))
        elif done and r == "G": self.go("10G", False)
        elif done and r == "X" and ok: self.go(after_easy(w))
        elif done: self.go(f"{w}E", True, start)
        elif r == "S": self.go(code, False)
        else: self.go(f"{w}E", False, start, code)
        offer = None
        if self.back >= 2 and w > 1: offer = f"{w-1}S"
        if self.ahead >= 2: offer = skip_to(w)
        if offer:
            self.back = self.ahead = 0
            normal = self.result(now)
            if st["tap"] == "use": self.go(offer, False)
            return f"{offer}/{normal}"

def prior(code):
    """A good run before the scenario starts, so the plan stands at `code`."""
    p = previous(code)
    if split(code)[1] == "E": return step(split(code)[0]), -48 + 7
    return p, -72 + 7

def plain(o):
    return None if o is None else [dict(kind="runWalk", rounds=2, run=240, walk=120), dict(kind="exercise", target=300),
        dict(kind="runWalk", rounds=2, run=240, walk=120)] if o == "mix" else \
        [dict(kind="runWalk", rounds=o[0], run=int(o[1]*60), walk=o[2]*60)] if isinstance(o, tuple) else \
        [dict(kind="runWalk", rounds=1, run=x*60, walk=120) for x in o]

def record(st):
    """A run as the Swift test reads it; what's normal is left out."""
    out = dict(code=st["code"], runs=[int(x*60) for x in did(st)])
    if st["own"]: out["own"] = dict(name="Own", warmUp=300, blocks=plain(st["own"]), coolDown=300)
    for key, normal in dict(walk=0, paused=False, feel="okay", comfy=True, c=1, checked=True, passed=None, reason=None).items():
        if st[key] != normal: out[key] = st[key]
    return out

def before(sc):
    """The good runs before the scenario, so the plan stands at its first session."""
    code = sc["steps"][0]["code"]
    if code == "1S": return []
    p, at = prior(code)
    runs = [(p, at)]
    # The Easy was run too, so the plan really stands at `code` (an own run doesn't place itself).
    if p[-1] in "XT" and split(code)[1] != "E": runs = [(p, at - 48), (f"{split(p)[0]}E", at)]
    return [dict(hour=at, run=dict(code=p, runs=[int(x*60) for x in runs_of(p)]) | (dict(passed=True) if p[-1] in "TG" else {})) for p, at in runs]

def write(golden):
    lines = ",\n".join(json.dumps(x, ensure_ascii=False) for x in golden)
    GOLDEN.write_text(f"[\n{lines}\n]\n")

def check():
    golden, where, problems, n = [], {}, [], 0
    for g in GROUPS:
        for sc in g["items"]:
            n += not sc["sub"]; sc["n"] = f"{n}{sc['sub']}"
            m, steps = Model(sc), []
            for i, st in enumerate(sc["steps"]):
                now = hrs(st) + (1 if st["kind"] == "run" else 0)
                got = None
                if st["kind"] == "run":
                    planned = m.result(hrs(st)).split(">")[0]
                    if st["code"] != planned and not (st["tap"] == "keep" or getattr(m, "kept", None) == st["code"]):
                        problems.append(f"{sc['n']}: runs {st['code']}, plan had {planned}")
                    m.kept = st["code"] if st["tap"] == "keep" else None
                    prev, m.last = m.last, hrs(st)
                    if st["checked"]: m.pending = None; got = m.judge(st, prev, now)
                    else: m.pending, m.prev = st, prev
                elif st["kind"] == "late":
                    p, m.pending = m.pending, None
                    m.judge(p, m.prev, now)
                got = got or m.result(now)
                if got != st["expect"]: problems.append(f"{sc['n']} day {st['day']}: written {st['expect']}, model {got}")
                step = dict(hour=hrs(st))
                if st["kind"] == "run": step["run"] = record(st)
                if st["kind"] == "late": step["lateCheckIn"] = True
                if st.get("tap"): step["tap"] = st["tap"]
                steps.append(step | dict(expect=st["expect"])); where[f"{sc['n']}/{i}"] = (st, steps[-1])
            golden.append(dict(n=sc["n"], title=sc["title"] or sc["why"]) | (dict(noteOpen=True) if sc["injury"] else {}) | dict(before=before(sc), steps=steps))
    write(golden)
    with tempfile.TemporaryDirectory() as tmp:
        answers = pathlib.Path(tmp) / "today.json"
        out = subprocess.run(["swift", "test", "--package-path", str(KIT), "--filter", "GoldenSetTests"],
                             env=os.environ | dict(GOLDEN_ANSWERS=str(answers)), capture_output=True, text=True)
        if out.returncode or not answers.exists(): raise SystemExit((out.stdout + out.stderr)[-3000:])
        for key, answer in json.loads(answers.read_text()).items():
            st, step = where[key]; st["today"] = answer
            if answer != st["expect"]: step["today"] = answer
    write(golden)
    return problems, n

if __name__ == "__main__":
    problems, n = check()
    print(sum(len(g["items"]) for g in GROUPS), "scenarios;", len(problems), "differ from the model"); print("\n".join(problems))
    for g in GROUPS:
        for sc in g["items"]:
            for st in sc["steps"]:
                if st["today"] != st["expect"]: print(f"{g['key']}{sc['n']:>4} day {st['day']}: new {st['expect']:<14} today {st['today']:<16} {sc['title'] or sc['why']}")
