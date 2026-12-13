#!/usr/bin/env python3
"""Сборка видеоинструкции «Пост А-Групп» (программа диспетчера поста для Windows).

Вход:  scenario/chapters.json — главы, субтитры и события (кадр, рамка, клик, приближение, чек).
       assets/shots/*.png и assets/shots/rects.json — экраны программы 1440×900 и координаты
       кнопок/полей (снимает test/video_shots_test.dart программы «Пост»). Рамку и клик можно задать именем из
       rects.json (берётся из кадра, который показан в этот момент) или координатами [x, y, w, h].
       voice/NN.mp3 — озвучка главы (если есть). Длиннее плана — глава растягивается.
Выход: compositions/chNN.html, index.html, subtitles/post-guide.srt, subtitles/youtube-chapters.txt.

Запуск: python3 tools/build.py
"""
from __future__ import annotations

import html
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Окно программы: заголовок Windows TB + экран 1440×900, масштаб S, монитор с рамкой.
WW, SHOT_H, TB = 1440, 900, 34
WH = SHOT_H + TB
S = 0.79
BEZEL = 12
FW, FH = WW * S + 2 * BEZEL, WH * S + 2 * BEZEL
FX, FY = 56.0, 118.0
PANEL_X, PANEL_W = 1262, 600

INK = "#1F2127"
MUTED = "#8B8578"
GOLD = "#D8B36D"
GOLD_DK = "#B8862B"
GROUND = "#F8F6F1"
FRAME = "#2E3238"
TONES = {"gold": GOLD, "red": "#D0473A", "green": "#3C9A5F", "orange": "#E08A2E"}
FADE = 0.3

RECTS = json.loads((ROOT / "assets/shots/rects.json").read_text(encoding="utf-8"))["shots"]


def esc(s: str) -> str:
    return html.escape(s, quote=True)


def media_duration(path: Path) -> float | None:
    if not path.exists():
        return None
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True,
    )
    try:
        return float(out.stdout.strip())
    except ValueError:
        return None


def clamp(v: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, v))


CURSOR = ('<svg width="30" height="38" viewBox="0 0 30 38"><path d="M3 2 L3 30 L10 23.5 L15 35 L20.5 32.6 '
          'L15.6 21.4 L25 21.4 Z" fill="#fff" stroke="#16181C" stroke-width="2.4" stroke-linejoin="round"/></svg>')

WIN_BAR = (
    # Иконка окна — знак А-Групп (у программы пока стандартная иконка Flutter).
    f'<div class="winbar"><img src="assets/brand/app-icon.png" alt="" style="width:20px;height:20px;display:block"/>'
    f'<span data-layout-ignore>Пост А-Групп</span><div class="wctl"><i>&#8212;</i><i>&#9744;</i><i>&#10005;</i></div></div>'
)


def build_chapter(ch: dict, chapters: list, factor: float) -> tuple[str, float]:
    cid = f"ch{ch['num']:02d}"
    dur = ch["dur"] * factor
    events = sorted(ch.get("events", []), key=lambda e: e["t"])
    T = lambda t: round(t * factor, 3)  # noqa: E731

    shots = [e for e in events if "shot" in e]

    def shot_at(t: float) -> str | None:
        cur = None
        for e in shots:
            if e["t"] <= t + 1e-6:
                cur = e["shot"]
        return cur

    def rect(e: dict, key: str) -> list[float]:
        v = e[key]
        if isinstance(v, str):
            name = e.get("in") or shot_at(e["t"])
            names = v.split("+")
            rs = [RECTS[name][n] for n in names]
            x0 = min(r[0] for r in rs)
            y0 = min(r[1] for r in rs)
            x1 = max(r[0] + r[2] for r in rs)
            y1 = max(r[1] + r[3] for r in rs)
            return [x0, y0, x1 - x0, y1 - y0]
        if len(v) == 2:
            return [v[0], v[1], 0, 0]
        return list(v)

    cam_html: list[str] = []
    over_html: list[str] = []
    js: list[str] = []
    n = 0

    def tw(sel: str, frm: dict, to: dict, at: float, d: float, ease: str = "power2.out") -> None:
        to = dict(to, duration=round(d, 3), ease=ease, immediateRender=False)
        js.append(f'tl.fromTo("#{sel}", {json.dumps(frm)}, {json.dumps(to, ensure_ascii=False)}, {at:.3f});')

    # Кадры (перекрёстная смена).
    for i, e in enumerate(shots):
        n += 1
        sid = f"{cid}-s{n}"
        t = T(e["t"])
        first = i == 0
        cam_html.append(f'<img id="{sid}" class="shot" src="assets/shots/{e["shot"]}.png" alt="" '
                        f'style="opacity:{1 if first else 0}"/>')
        if not first:
            tw(sid, {"opacity": 0}, {"opacity": 1}, t, e.get("fade", FADE), "power1.inOut")
        if i + 1 < len(shots):
            t2 = T(shots[i + 1]["t"]) + shots[i + 1].get("fade", FADE)
            tw(sid, {"opacity": 1}, {"opacity": 0}, t2, 0.01, "none")

    # Курсор мыши: двигается к каждому клику.
    clicks = [e for e in events if "click" in e]
    cur_id = f"{cid}-cur"
    if clicks:
        cam_html.append(f'<div id="{cur_id}" class="cursor">{CURSOR}</div>')
        pos = None
        for k, e in enumerate(clicks):
            x, y, w, h = rect(e, "click")
            cx, cy = x + w / 2, y + h / 2 + TB
            if "dx" in e:
                cx += e["dx"]
            t = T(e["t"])
            if pos is None:
                start = (cx + 160, cy + 120)
                tw(cur_id, {"opacity": 0, "x": start[0], "y": start[1]}, {"opacity": 1, "x": start[0], "y": start[1]},
                   max(0, t - 1.0), 0.25, "power1.out")
                pos = start
            mv = min(0.7, max(0.25, t - (T(clicks[k - 1]["t"]) if k else t - 1.0) - 0.15))
            tw(cur_id, {"x": pos[0], "y": pos[1]}, {"x": cx, "y": cy}, t - mv, mv, "power2.inOut")
            pos = (cx, cy)
            n += 1
            rid = f"{cid}-r{n}"
            cam_html.append(f'<div id="{rid}" class="ripple" style="left:{cx - 26:.1f}px;top:{cy - 26:.1f}px"></div>')
            tw(rid, {"opacity": 0.95, "scale": 0.3}, {"opacity": 0, "scale": 1.6}, t, 0.55, "power2.out")
            tw(cur_id, {"scale": 1}, {"scale": 0.86}, t, 0.08, "power1.out")
            tw(cur_id, {"scale": 0.86}, {"scale": 1}, t + 0.08, 0.12, "power1.out")
        last = T(clicks[-1]["t"])
        hide = T(ch.get("cursor_hide", clicks[-1]["t"] + 1.6))
        if hide < dur - 0.2 and hide > last:
            tw(cur_id, {"opacity": 1}, {"opacity": 0}, hide, 0.3, "power1.in")

    # Рамки.
    for e in events:
        if "box" not in e:
            continue
        n += 1
        bid = f"{cid}-b{n}"
        x, y, w, h = rect(e, "box")
        pad = e.get("pad", 8)
        col = TONES[e.get("tone", "gold")]
        dim = "box-shadow:0 0 0 2400px rgba(18,18,20,0.34);" if e.get("dim", True) else ""
        cam_html.append(f'<div id="{bid}" class="hl" style="left:{x - pad:.1f}px;top:{y - pad + TB:.1f}px;'
                        f'width:{w + 2 * pad:.1f}px;height:{h + 2 * pad:.1f}px;border-color:{col};{dim}"></div>')
        t = T(e["t"])
        d = e.get("d", 2.0) * factor
        tw(bid, {"opacity": 0, "scale": 1.05}, {"opacity": 1, "scale": 1}, t, 0.3)
        tw(bid, {"opacity": 1}, {"opacity": 0}, t + d, 0.25, "power2.in")

    # Приближения камеры (окно 1440×934): к центру рамки с масштабом s, через d — обратно.
    zooms = [e for e in events if "zoom" in e]
    state = (0.0, 0.0, 1.0)
    for k, e in enumerate(zooms):
        x, y, w, h = rect(e, "zoom")
        cx, cy = x + w / 2, y + h / 2 + TB
        s = e.get("s", 1.8)
        tx = clamp(WW / 2 - s * cx, WW - WW * s, 0)
        ty = clamp(WH / 2 - s * cy, WH - WH * s, 0)
        t = T(e["t"])
        target = (round(tx, 1), round(ty, 1), s)
        tw(f"{cid}-cam", {"x": state[0], "y": state[1], "scale": state[2]},
           {"x": target[0], "y": target[1], "scale": target[2]}, t, e.get("speed", 0.8), "power2.inOut")
        state = target
        nxt = T(zooms[k + 1]["t"]) if k + 1 < len(zooms) else None
        if "d" in e:
            back = t + e["d"] * factor
            if nxt is None or back + 0.8 <= nxt:
                tw(f"{cid}-cam", {"x": state[0], "y": state[1], "scale": state[2]}, {"x": 0, "y": 0, "scale": 1},
                   back, 0.8, "power2.inOut")
                state = (0.0, 0.0, 1.0)

    # Чек / лента из принтера поверх сцены.
    for e in events:
        if "paper" not in e:
            continue
        n += 1
        pid = f"{cid}-p{n}"
        t = T(e["t"])
        d = e.get("d", 4.0) * factor
        w = e.get("w", 300)
        left, top = e.get("at", [820, 150])
        over_html.append(f'<div id="{pid}" class="paper" style="left:{left}px;top:{top}px;width:{w}px">'
                         f'<img src="assets/shots/{e["paper"]}.png" alt=""/></div>')
        tw(pid, {"opacity": 0, "y": 80, "rotation": -4}, {"opacity": 1, "y": 0, "rotation": -1.5}, t, 0.7, "power3.out")
        if t + d < dur - 0.1:
            tw(pid, {"opacity": 1}, {"opacity": 0}, t + d, 0.35, "power1.in")

    # Медленный «дрейф» монитора: кадр не застывает, пока камера стоит.
    tw(f"{cid}-mon", {"scale": 1.0}, {"scale": 1.018}, 0.0, dur, "none")

    # Правая панель: заголовок, оглавление, субтитры.
    kind = ch.get("panel", "chapter")
    if kind == "intro":
        head = (f'<div id="{cid}-intro" class="intro">'
                f'<img id="{cid}-logo" class="logo" src="assets/brand/app-icon.png" alt=""/>'
                f'<div id="{cid}-l1" class="big">Пост<br/>А-Групп</div>'
                f'<div id="{cid}-l2" class="sub2">Программа диспетчера поста: путевые листы и реестр ПЛ</div></div>')
        tw(f"{cid}-logo", {"opacity": 0, "scale": 0.7}, {"opacity": 1, "scale": 1}, 0.1, 0.8, "back.out(1.5)")
        tw(f"{cid}-l1", {"opacity": 0, "y": 30}, {"opacity": 1, "y": 0}, 0.5, 0.6, "power3.out")
        tw(f"{cid}-l2", {"opacity": 0, "y": 20}, {"opacity": 1, "y": 0}, 0.9, 0.6, "power3.out")
        tw(f"{cid}-mon", {"opacity": 0, "y": 120}, {"opacity": 1, "y": 0}, 0.3, 1.1, "power3.out")
    elif kind == "outro":
        head = (f'<div id="{cid}-intro" class="intro">'
                f'<img id="{cid}-logo" class="logo" src="assets/brand/app-icon.png" alt=""/>'
                f'<div id="{cid}-l1" class="big2">Вопросы — администратору сайта</div>'
                f'<div id="{cid}-l2" class="sub2 gold">Хорошей смены!</div></div>')
        tw(f"{cid}-logo", {"opacity": 0, "scale": 0.8}, {"opacity": 1, "scale": 1}, 0.2, 0.7, "back.out(1.4)")
        tw(f"{cid}-l1", {"opacity": 0, "y": 30}, {"opacity": 1, "y": 0}, 0.4, 0.6, "power3.out")
        tw(f"{cid}-l2", {"opacity": 0, "y": 20}, {"opacity": 1, "y": 0}, 1.4, 0.6, "power3.out")
        tw(f"{cid}-black", {"opacity": 0}, {"opacity": 1}, dur - 1.1, 1.0, "power1.in")
    else:
        toc = []
        for c in chapters:
            if c.get("panel", "chapter") != "chapter":
                continue
            on = " on" if c["num"] == ch["num"] else ""
            toc.append(f'<div class="toc-i{on}"><span class="toc-n">{c["num"]}</span>{esc(c["title"])}</div>')
        head = (f'<div id="{cid}-head" class="head">'
                f'<div id="{cid}-kick" class="kicker">ПОСТ А-ГРУПП · ГЛАВА {ch["num"]}</div>'
                f'<div id="{cid}-title" class="title">{esc(ch["title"])}</div></div>'
                f'<div id="{cid}-toc" class="toc">{"".join(toc)}</div>')
        tw(f"{cid}-title", {"opacity": 0, "x": -24}, {"opacity": 1, "x": 0}, 0.0, 0.5, "power3.out")
        tw(f"{cid}-kick", {"opacity": 0}, {"opacity": 1}, 0.0, 0.3, "power1.out")

    subs_html = []
    for k, (a, b, text) in enumerate(ch["subs"]):
        sid = f"{cid}-c{k}"
        small = " small" if len(text) > 58 else ""
        subs_html.append(f'<div id="{sid}" class="cap{small}">{esc(text).replace("А-Групп", "<span style=\"white-space:nowrap\">А-Групп</span>")}</div>')
        tw(sid, {"opacity": 0, "y": 12}, {"opacity": 1, "y": 0}, T(a), 0.25, "power2.out")
        tw(sid, {"opacity": 1}, {"opacity": 0}, T(b), 0.2, "power1.in")

    doc = f'''<template>
  <style>
    #root {{ position: absolute; inset: 0; background: {GROUND}; font-family: "Inter", sans-serif; color: {INK}; overflow: hidden; }}
    #root .glow {{ position: absolute; left: -200px; top: -260px; width: 1500px; height: 1100px;
      background: radial-gradient(closest-side, rgba(216,179,109,0.16), rgba(216,179,109,0)); }}
    #root .mon {{ transform-origin: 50% 45%; position: absolute; left: {FX:.1f}px; top: {FY:.1f}px; width: {FW:.1f}px; height: {FH + 92:.1f}px; }}
    #root .frame {{ position: absolute; left: 0; top: 0; width: {FW:.1f}px; height: {FH:.1f}px; border-radius: 20px; background: {FRAME};
      box-shadow: 0 34px 80px rgba(46,50,56,0.26), inset 0 0 0 2px #454B54; }}
    #root .neck {{ position: absolute; left: {FW / 2 - 70:.1f}px; top: {FH:.1f}px; width: 140px; height: 70px;
      background: linear-gradient(#3A3F46, #2B2F35); clip-path: polygon(14% 0, 86% 0, 100% 100%, 0 100%); }}
    #root .base {{ position: absolute; left: {FW / 2 - 190:.1f}px; top: {FH + 68:.1f}px; width: 380px; height: 16px; border-radius: 10px;
      background: #2B2F35; box-shadow: 0 14px 30px rgba(46,50,56,0.25); }}
    #root .screen {{ position: absolute; left: {BEZEL}px; top: {BEZEL}px; width: {WW * S:.1f}px; height: {WH * S:.1f}px;
      border-radius: 6px; overflow: hidden; background: #fff; }}
    #root .scale {{ position: absolute; left: 0; top: 0; width: {WW}px; height: {WH}px; transform: scale({S}); transform-origin: 0 0; }}
    #root .cam {{ position: absolute; left: 0; top: 0; width: {WW}px; height: {WH}px; transform-origin: 0 0; }}
    #root .winbar {{ position: absolute; left: 0; top: 0; width: {WW}px; height: {TB}px; background: #fff; border-bottom: 1px solid #E6E2DA;
      display: flex; align-items: center; gap: 10px; padding-left: 14px; font-size: 15px; color: #33363B; font-family: "Inter", sans-serif; }}
    #root .wctl {{ margin-left: auto; display: flex; height: {TB}px; }}
    #root .wctl i {{ font-style: normal; width: 52px; display: flex; align-items: center; justify-content: center; font-size: 15px; color: #444; }}
    #root .shot {{ position: absolute; left: 0; top: {TB}px; width: {WW}px; height: {SHOT_H}px; display: block; }}
    #root .hl {{ position: absolute; border: 4px solid {GOLD}; border-radius: 12px; opacity: 0; }}
    #root .ripple {{ position: absolute; width: 52px; height: 52px; border-radius: 50%; border: 4px solid {GOLD};
      background: rgba(216,179,109,0.3); opacity: 0; }}
    #root .cursor {{ position: absolute; left: -4px; top: -3px; width: 30px; height: 38px; opacity: 0;
      filter: drop-shadow(0 3px 4px rgba(0,0,0,0.3)); transform-origin: 4px 3px; }}
    #root .paper {{ position: absolute; opacity: 0; background: #fff; padding: 8px; border-radius: 6px;
      box-shadow: 0 30px 60px rgba(31,33,39,0.32), 0 0 0 1px #E3DED3; }}
    #root .paper img {{ width: 100%; display: block; }}
    #root .panel {{ position: absolute; left: {PANEL_X}px; top: 0; width: {PANEL_W}px; height: 1080px; }}
    #root .head {{ position: absolute; left: 0; top: 92px; width: {PANEL_W}px; }}
    #root .kicker {{ font-size: 22px; font-weight: 700; letter-spacing: 0.08em; color: #94691C; }}
    #root .title {{ font-size: 50px; font-weight: 800; line-height: 1.08; letter-spacing: -0.02em; margin-top: 14px; opacity: 0; }}
    #root .toc {{ position: absolute; left: 0; top: 318px; width: {PANEL_W}px; }}
    #root .toc-i {{ font-size: 21px; line-height: 31px; color: #6B655A; font-weight: 500; }}
    #root .toc-i.on {{ color: {INK}; font-weight: 700; }}
    #root .toc-n {{ display: inline-block; width: 40px; color: #857D6C; font-weight: 700; }}
    #root .toc-i.on .toc-n {{ color: #94691C; }}
    #root .cap {{ position: absolute; left: 0; bottom: 92px; width: {PANEL_W}px; padding-left: 24px; border-left: 6px solid {GOLD};
      font-size: 36px; font-weight: 600; line-height: 1.24; opacity: 0; }}
    #root .cap.small {{ font-size: 31px; }}
    #root .intro {{ position: absolute; left: 0; top: 220px; width: {PANEL_W}px; }}
    #root .logo {{ width: 160px; height: 160px; display: block; opacity: 0;
      filter: drop-shadow(0 18px 34px rgba(52,57,64,0.3)); }}
    #root .big {{ font-size: 96px; font-weight: 900; letter-spacing: -0.035em; line-height: 0.98; margin-top: 34px; opacity: 0; }}
    #root .big2 {{ font-size: 64px; font-weight: 900; letter-spacing: -0.03em; line-height: 1.05; margin-top: 40px; opacity: 0; }}
    #root .sub2 {{ font-size: 34px; font-weight: 600; color: #6F6A60; margin-top: 22px; line-height: 1.25; opacity: 0; }}
    #root .sub2.gold {{ color: #94691C; }}
    #root .black {{ position: absolute; inset: 0; background: #000; opacity: 0; }}
  </style>
  <div id="root" data-composition-id="{cid}" data-width="1920" data-height="1080">
    <div class="glow" data-layout-allow-overflow></div>
    <div id="{cid}-mon" class="mon">
      <div class="neck"></div>
      <div class="base"></div>
      <div class="frame"></div>
      <div class="screen" data-layout-allow-overflow data-layout-allow-overlap>
        <div class="scale">
          <div id="{cid}-cam" class="cam">
            {WIN_BAR}
            {chr(10).join("            " + h for h in cam_html).strip()}
          </div>
        </div>
      </div>
    </div>
    <div class="panel" data-layout-allow-overlap>
      {head}
      {"".join(subs_html)}
    </div>
    {''.join(over_html)}
    <div id="{cid}-black" class="black"></div>
  </div>
  <script>
    window.__timelines = window.__timelines || {{}};
    const tl = gsap.timeline({{ paused: true }});
    {chr(10).join("    " + j for j in js).strip()}
    tl.set({{}}, {{}}, {dur:.3f});
    window.__timelines["{cid}"] = tl;
  </script>
</template>
'''
    return doc, dur, [T(e['t']) for e in clicks]


def srt_time(t: float) -> str:
    ms = int(round(t * 1000))
    h, ms = divmod(ms, 3600000)
    m, ms = divmod(ms, 60000)
    s, ms = divmod(ms, 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"


def main() -> None:
    data = json.loads((ROOT / "scenario/chapters.json").read_text(encoding="utf-8"))
    chapters = data["chapters"]
    (ROOT / "compositions").mkdir(exist_ok=True)
    (ROOT / "subtitles").mkdir(exist_ok=True)
    for old in (ROOT / "compositions").glob("ch*.html"):
        old.unlink()

    hosts, audios, srt, yt = [], [], [], []
    t0 = 0.0
    cue = 1
    for i, ch in enumerate(chapters):
        vpath = ROOT / "voice" / f"{ch['num']:02d}.mp3"
        vdur = media_duration(vpath)
        factor = 1.0
        if vdur:
            factor = max(1.0, (vdur + 0.4 + 0.6) / ch["dur"])
        # Фразы NN-1.mp3, NN-2.mp3… (их режет split_voice.py из agroup-site, video/driver-guide/tools):
        # каждая встаёт на начало своего субтитра, субтитр сдвигается, если предыдущая фраза ещё звучит.
        parts = [ROOT / "voice" / f"{ch['num']:02d}-{k}.mp3" for k in range(1, len(ch["subs"]) + 1)]
        placed = []
        if vdur and all(x.exists() for x in parts):
            pdur = [media_duration(x) or 0.0 for x in parts]
            for _ in range(3):
                placed, end = [], 0.0
                for (a, _b, _t), d in zip(ch["subs"], pdur):
                    st = max(a * factor, end + 0.25 if placed else a * factor)
                    placed.append((st, d)); end = st + d
                need = (end + 0.6) / ch["dur"]
                if need <= factor + 1e-6:
                    break
                factor = need
            subs = []
            for k, ((a, b, text), (st, d)) in enumerate(zip(ch["subs"], placed)):
                nxt = placed[k + 1][0] - 0.15 if k + 1 < len(placed) else ch["dur"] * factor - 0.2
                fin = min(nxt, max(b * factor, st + d + 0.3))
                subs.append([round(st / factor, 3), round(fin / factor, 3), text])
            ch = {**ch, "subs": subs}
        doc, dur, click_times = build_chapter(ch, chapters, factor)
        cid = f"ch{ch['num']:02d}"
        (ROOT / "compositions" / f"{cid}.html").write_text(doc, encoding="utf-8")
        hosts.append(
            f'      <div id="{cid}" data-composition-id="{cid}" data-composition-src="compositions/{cid}.html"\n'
            f'        data-start="{t0:.2f}" data-duration="{dur:.2f}" data-track-index="1" data-track-kind="graphics"\n'
            f'        data-width="1920" data-height="1080"></div>')
        for k, ct in enumerate(click_times):
            audios.append(f'      <audio id="click-{cid}-{k}" class="clip" src="assets/sfx/click.wav" data-start="{t0 + ct:.2f}"\n'
                          f'        data-duration="0.06" data-track-index="6" data-volume="0.35"></audio>')
        if placed:
            for k, ((st, d), x) in enumerate(zip(placed, parts), 1):
                audios.append(f'      <audio id="voice-{cid}-{k}" class="clip" src="voice/{x.name}" data-start="{t0 + st:.2f}"\n'
                              f'        data-duration="{d:.2f}" data-track-index="5" data-volume="1"></audio>')
        elif vdur:
            audios.append(f'      <audio id="voice-{cid}" class="clip" src="voice/{vpath.name}" data-start="{t0 + 0.4:.2f}"\n'
                          f'        data-duration="{vdur:.2f}" data-track-index="5" data-volume="1"></audio>')
        for a, b, text in ch["subs"]:
            srt.append(f"{cue}\n{srt_time(t0 + a * factor)} --> {srt_time(t0 + b * factor)}\n{text}\n")
            cue += 1
        if ch.get("panel", "chapter") == "chapter" or i == 0:
            m, s = divmod(int(t0), 60)
            yt.append(f"{m:02d}:{s:02d} {ch['title'] if i else 'Начало'}")
        print(f"{cid}  {t0:7.2f}  {dur:6.2f} s  x{factor:.2f}  {ch['title']}" + (f"  (голос {vdur:.1f} с" + (f", фраз {len(placed)})" if placed else ")") if vdur else ""))
        t0 += dur

    index = f'''<!doctype html>
<html lang="ru">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=1920, height=1080" />
    <title>«Пост А-Групп» — видеоинструкция</title>
    <script src="https://cdn.jsdelivr.net/npm/gsap@3.15.0/dist/gsap.min.js"></script>
    <style>
      * {{ margin: 0; padding: 0; box-sizing: border-box; }}
      html, body {{ margin: 0; width: 1920px; height: 1080px; overflow: hidden; background: {GROUND}; }}
      #root {{ position: relative; width: 100%; height: 100%; }}
    </style>
  </head>
  <body>
    <!-- Собрано tools/build.py из scenario/chapters.json. Правки — в сценарии, затем пересборка. -->
    <div id="root" data-composition-id="main" data-start="0" data-duration="{t0:.2f}" data-width="1920" data-height="1080">
{chr(10).join(hosts)}
{chr(10).join(audios)}
    </div>
    <script>
      window.__timelines = window.__timelines || {{}};
      window.__timelines["main"] = gsap.timeline({{ paused: true }});
    </script>
  </body>
</html>
'''
    (ROOT / "index.html").write_text(index, encoding="utf-8")
    (ROOT / "subtitles/post-guide.srt").write_text("\n".join(srt), encoding="utf-8")
    (ROOT / "subtitles/youtube-chapters.txt").write_text("\n".join(yt) + "\n", encoding="utf-8")
    print(f"Итого: {t0:.2f} с ({int(t0 // 60)}:{int(t0 % 60):02d})")


if __name__ == "__main__":
    main()
