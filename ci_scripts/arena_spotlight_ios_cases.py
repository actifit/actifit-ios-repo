#!/usr/bin/env python3
"""Writes ActifitTests/arena_spotlight_ios.jsonl: iOS share prefills and Unicode edge cases, each
scored by the website's copy of the Spotlight bot's quality check (identical to the bot's).

ArenaSpotlightQualityTests runs ArenaSpotlightQuality on every line and expects the same verdict.
Android's corpus (ActifitTests/arena_spotlight_corpus.jsonl, from actifit/actifit
scripts/arena_spotlight_corpus) covers real replies and junk; this one adds what the iOS app
itself writes (its Localizable.strings and level labels) and the places where Swift and ICU
differ from JS (case mapping, canonical equivalence, UTF-16 lengths, emoji).

    python ci_scripts/arena_spotlight_ios_cases.py ../actifit-landingpage

Needs node. Re-run when the bot's check or the iOS share strings change.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCALES = ["ar", "de", "hi", "it", "ko", "nl", "pt-PT", "yo"]
ENGLISH = {
    "arena_share_head": "Day %1$ld/%2$ld of the %3$@ ✅",
    "arena_share_head_session": "Session %1$ld/%2$ld of the %3$@ ✅",
    "arena_share_join": "join me",
    "arena_level_easy": "Easy", "arena_level_standard": "Standard", "arena_level_hard": "Hard",
}
TITLES = ["14-Day Mobility Challenge", "Hold Strong", "Move More! Challenge", "Stretch. Breathe. Repeat",
          "Eighty Character Official Arena Title For Testing The Prefill Head Limits Ok Yes"]
MINE = ["My hips feel so much looser after this week, really enjoying it.",
        "Felt good again today",
        "오늘 플랭크가 훨씬 쉬웠어요 다리도 덜 아파요",
        "آج کی ورزش بہت اچھی رہی",
        "Heute war die Plank viel leichter, mein Rumpf wird endlich stärker."]
EDGE = [
    "Ημέρα τρία. Οι σανίδες ήταν πολύ πιο εύκολες ΣΉΜΕΡΑ, ο κορμός μου ΔΥΝΑΜΏΝΕΙ ΤΕΛΟΣ",
    "ΟΔΟΣ ΟΔΟΣ ΟΔΟΣ ΟΔΟΣ ΟΔΟΣ ΟΔΟΣ ΟΔΟΣ",
    "ΣΑΣ ΕΥΧΑΡΙΣΤΩ ΓΙΑ ΤΗΝ ΠΡΟΚΛΗΣΗ ΣΑΣ ΣΑΣ ΣΑΣ σας σας σας",
    "ΣΗΜΕΡΑ ΟΙ ΑΣΚΗΣΕΙΣ ΗΤΑΝ ΠΙΟ ΕΥΚΟΛΕΣ ΑΠΟ ΠΟΤΕ, ΤΕΛΟΣ",
    "ΑΣΣΟΣ ΒΑΣΣΟΣ ΚΟΣΣΟΣ ΜΑΣΣΟΣ ΛΑΣΣΟΣ ΝΑΣΣΟΣ",
    "Σ Σ Σ μια ΑΣ. ΟΔΟΣ'Σ οδΟΣ-α ΤΕΛΟΣ\u00adΤΟΥ ΣΧΟΛΕΙΟΥ ΕΙΝΑΙ ΚΑΛΟΣ",
    "İstanbul'da bugün çok güzel bir antrenman yaptım, kollarım güçlendi",
    "ééé café café résumé naïve façade jalapeño piñata",
    "café café café café café café café café",
    "йцўк фыва ячсм today my legs are burning after the routine",
    "\U0001F4AA\U0001F3FD‍♂️ strong today, planks felt way easier than last week",
    "Day 3/14 of the Hold Strong ✅ — join me: httpſ://actifit.io/arena #actifit felt really good today",
    "Day 3/14 of the Hold Strong ✅ — join me: actiﬁt.io/arena #actifit felt really good today",
    "Day 3/14 of the Hold Strong ✅ — join me: ACTIFIT.IO/ARENA #ACTIFIT #ACTIFITARENA",
    "\U0001F600" * 41 + " Day 3/14 ✅ — join me: actifit.io/arena",
    "今天平板支撑轻松多了", "今天平板支撑轻松多了，核心力量终于变强",
    "오늘 좋았어요", "आज प्लैंक बहुत आसान लगा", "आज प्लैंक बहुत आसान लगा, मेरी कोर अब पहले से ज़्यादा मज़बूत है",
    "ﾌﾟﾗﾝｸが楽になった", "Ｐｌａｎｋｓ ｆｅｌｔ ｍｕｃｈ ｅａｓｉｅｒ ｔｏｄａｙ ｒｅａｌｌｙ",
    "Planks felt much　easier﻿today, my core is stronger",
    "great\u000bgreat\u000bgreat\u000bgreat\u000bgreat\u000bnice\u000bgood",
    "Planks felt much easier today my core is finally getting stronger",
]


def strings_file(locale):
    """A Localizable.strings as a dict (the simple "key" = "value"; lines this app writes)."""
    out = {}
    text = (ROOT / "Actifit" / "Controllers" / (locale + ".lproj") / "Localizable.strings").read_text(encoding="utf-8")
    for m in re.finditer(r'^"([^"]+)"\s*=\s*"((?:[^"\\]|\\.)*)";', text, re.M):
        out[m.group(1)] = m.group(2).replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")
    return out


def fmt(pattern, n, total, title):
    return pattern.replace("%1$ld", str(n)).replace("%2$ld", str(total)).replace("%3$@", title)


def body(head, detail, join):
    s = head + (" " + detail.strip() if detail.strip() else "")
    return s + " — " + join + ": actifit.io/arena #actifit #actifitarena"


def cases():
    out = list(EDGE)
    for s in [ENGLISH] + [{**ENGLISH, **strings_file(l)} for l in LOCALES]:
        levels = [s["arena_level_easy"], s["arena_level_standard"], s["arena_level_hard"]]
        details = ["", "Hold Strong routine", "Plank Ladder (" + levels[1] + ")", "Hold Strong routine (" + levels[2] + ").",
                   "Push It! Core Blast (" + levels[0] + ")",
                   "Full Body Strength Builder With Planks And Wall Sits For Everyone (" + levels[2] + ")"]
        for key in ("arena_share_head", "arena_share_head_session"):
            for title in TITLES:
                for detail in details:
                    p = body(fmt(s[key], 3, 14, title), detail, s["arena_share_join"])
                    out += [p, p + "\n" + p]
                    out += [p + " " + m for m in MINE] + [MINE[0] + "\n" + p]
    return list(dict.fromkeys(out))


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    web = Path(sys.argv[1]) / "utils"
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        shutil.copy(web / "arenaShare.js", t / "arenaShare.js")
        src = (web / "arenaSpotlight.js").read_text(encoding="utf-8").replace("from './arenaShare'", "from './arenaShare.js'")
        (t / "arenaSpotlight.js").write_text(src, encoding="utf-8")
        (t / "package.json").write_text('{"type":"module"}', encoding="utf-8")
        (t / "cases.json").write_text(json.dumps(cases(), ensure_ascii=False), encoding="utf-8")
        (t / "score.mjs").write_text(
            "import { qualityCheck } from './arenaSpotlight.js'\n"
            "import { readFileSync } from 'fs'\n"
            "for (const t of JSON.parse(readFileSync('cases.json', 'utf8'))) {\n"
            "  const r = qualityCheck(t)\n"
            "  console.log(JSON.stringify({ t, r: r.ok ? '' : r.reason }))\n"
            "}\n", encoding="utf-8")
        res = subprocess.run(["node", "score.mjs"], cwd=t, capture_output=True, check=True)
    dest = ROOT / "ActifitTests" / "arena_spotlight_ios.jsonl"
    dest.write_bytes(res.stdout.replace(b"\r\n", b"\n"))
    print("wrote", dest, res.stdout.count(b"\n"), "cases")


if __name__ == "__main__":
    main()
