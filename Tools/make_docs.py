#!/usr/bin/env python3
"""Builds docs/preview.html — an offline look gallery rendered with the baked LUTs.

    python Tools/make_docs.py
    python Tools/make_docs.py --photos research/samples/p1.jpg,research/samples/p2.jpg,research/samples/p3.jpg

For every sample photo and every look in LUTManifest.json the script applies the
cube (with the look's default exposure trim, matching the app defaults) and
writes a JPEG into docs/looks/. The HTML page switches between photos without
reloading.
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
ROOT = TOOLS_DIR.parent
sys.path.insert(0, str(TOOLS_DIR))

from eval_looks import apply_look, load_photo, to_image  # noqa: E402
from lut_io import load_cube  # noqa: E402

RESOURCES = ROOT / "LumaFilm" / "Resources"
DOCS = ROOT / "docs"
LOOKS_DIR = DOCS / "looks"


def build_images(photos: list[Path], width: int = 720, quality: int = 84) -> tuple[list[dict], list[dict]]:
    LOOKS_DIR.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((RESOURCES / "LUTManifest.json").read_text(encoding="utf-8"))
    looks = manifest["looks"]

    photo_entries = []
    for index, photo in enumerate(photos, 1):
        rgb = load_photo(photo, max_side=width)
        image = to_image(rgb)
        if image.width > width:
            image = image.resize((width, round(image.height * width / image.width)))
        image.save(LOOKS_DIR / f"p{index}_original.jpg", quality=quality, optimize=True)
        for entry in looks:
            cube = load_cube(RESOURCES / entry["file"])
            out = apply_look(rgb, cube, intensity=entry.get("defaultIntensity", 1.0),
                             exposure_ev=entry.get("defaultExposure", 0.0))
            im = to_image(out)
            if im.size != image.size:
                im = im.resize(image.size)
            im.save(LOOKS_DIR / f"p{index}_{entry['id']}.jpg", quality=quality, optimize=True)
        photo_entries.append({
            "index": index,
            "label": ["独木舟 · 冷调湖面", "林间小狗 · 柔和绿", "峡湾 · 高饱和蓝"][index - 1] if index <= 3 else f"样张 {index}",
        })
        print(f"[gallery] photo {index}: {photo.name}")
    return manifest, photo_entries


def esc(text: str) -> str:
    return (text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
            .replace('"', "&quot;"))


def build_html(manifest: dict, photos: list[dict]) -> str:
    looks = manifest["looks"]
    cards = []
    for entry in looks:
        swatch = "".join(f'<span style="background:{c}"></span>' for c in entry["swatch"])
        film = entry["film"].replace("_", " ")
        paper = (entry.get("print") or "direct scan").replace("_", " ")
        kind_zh = "电影负片 → 电影正片" if entry["kind"] == "cinema" else "彩色负片 → 相纸"
        cards.append(f"""
        <article class="card" data-look="{esc(entry['id'])}">
          <div class="card-media">
            <img class="shot" data-photo="1" src="looks/p1_{esc(entry['id'])}.jpg" alt="{esc(entry['brand'])} {esc(entry['name'])}" loading="lazy">
            <span class="badge">{esc(entry['categoryZh'])}</span>
          </div>
          <div class="swatch">{swatch}</div>
          <h3>{esc(entry['brand'])} {esc(entry['name'])}</h3>
          <p class="tag">{esc(entry['taglineZh'])}</p>
          <p class="meta">{esc(kind_zh)}<br><span>{esc(film)} → {esc(paper)}</span></p>
        </article>""")

    original_swatch = "".join(f'<span style="background:{c}"></span>' for c in ["#18181C", "#5E5E66", "#B9B9BF", "#F2F0EA"])
    original = f"""
        <article class="card card-original">
          <div class="card-media">
            <img class="shot" data-photo="1" src="looks/p1_original.jpg" alt="原图" loading="lazy">
            <span class="badge badge-alt">原片</span>
          </div>
          <div class="swatch">{original_swatch}</div>
          <h3>原片 Original</h3>
          <p class="tag">未经处理的 sRGB 画面，用于与胶片渲染结果对照。</p>
          <p class="meta">输入信号<br><span>sRGB 编码 · 全范围</span></p>
        </article>"""

    photo_buttons = "".join(
        f'<button class="photo-tab{" is-active" if p["index"] == 1 else ""}" data-photo="{p["index"]}">'
        f'<img src="looks/p{p["index"]}_original.jpg" alt="{esc(p["label"])}"><span>{esc(p["label"])}</span></button>'
        for p in photos
    )

    look_rows = "".join(
        f"<tr><td><b>{esc(e['brand'])} {esc(e['name'])}</b></td><td>{esc(e['categoryZh'])}</td>"
        f"<td><code>{esc(e['film'])}</code></td><td><code>{esc(e.get('print') or '—')}</code></td>"
        f"<td>{esc('+' + format(e.get('defaultExposure', 0), '.2f') + ' EV')}</td></tr>"
        for e in looks
    )

    photo_json = json.dumps(photos)
    return f"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>LumaFilm · iOS 相机与 LUT 暗房 — 胶片效果预览</title>
<style>
  :root {{
    --ink:#0c0c0f; --surface:#16161a; --raised:#202027; --line:rgba(255,255,255,.08);
    --text:#f5f1e8; --muted:#a39f96; --faint:#6f6b64; --amber:#e9a65c; --teal:#6fbcc6;
  }}
  * {{ box-sizing:border-box; }}
  html {{ scroll-behavior:smooth; }}
  body {{ margin:0; background:var(--ink); color:var(--text);
    font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC","Hiragino Sans GB","Microsoft YaHei",sans-serif;
    -webkit-font-smoothing:antialiased; line-height:1.55; }}
  a {{ color:var(--amber); text-decoration:none; }}
  code {{ font-family:"SF Mono",ui-monospace,Consolas,monospace; font-size:.86em; color:#d9d3c7; background:rgba(255,255,255,.05); padding:1px 5px; border-radius:5px; }}
  .wrap {{ max-width:1180px; margin:0 auto; padding:0 24px; }}
  header.hero {{ padding:72px 0 40px; position:relative; overflow:hidden; }}
  header.hero::before {{ content:""; position:absolute; inset:-30% -10% auto -10%; height:520px;
    background:radial-gradient(closest-side,rgba(233,166,92,.20),transparent 70%),radial-gradient(closest-side at 80% 30%,rgba(111,188,198,.14),transparent 70%);
    filter:blur(10px); pointer-events:none; }}
  .hero-inner {{ position:relative; display:grid; grid-template-columns:1.25fr .75fr; gap:36px; align-items:center; }}
  .eyebrow {{ color:var(--amber); letter-spacing:.22em; font-size:12px; font-weight:700; text-transform:uppercase; }}
  h1 {{ font-family:"New York","Songti SC","Noto Serif SC",Georgia,serif; font-size:clamp(36px,5vw,58px); line-height:1.08; margin:12px 0 14px; font-weight:700; }}
  h1 em {{ color:var(--amber); font-style:normal; }}
  .lead {{ color:var(--muted); font-size:17px; max-width:640px; margin:0 0 22px; }}
  .chips {{ display:flex; flex-wrap:wrap; gap:8px; margin-bottom:26px; }}
  .chip {{ font-size:12px; font-weight:600; padding:6px 12px; border-radius:999px; background:var(--raised); border:1px solid var(--line); color:var(--text); }}
  .chip b {{ color:var(--amber); }}
  .hero-card {{ background:linear-gradient(160deg,#1d1d24,#101014); border:1px solid var(--line); border-radius:26px; padding:22px; box-shadow:0 30px 60px -30px rgba(0,0,0,.8); transform:rotate(2deg); }}
  .hero-card .strip {{ display:flex; height:120px; border-radius:16px; overflow:hidden; border:6px solid #f2ecdf; border-top-width:20px; border-bottom-width:20px; background:#000; gap:0; }}
  .hero-card .strip span {{ flex:1; }}
  .hero-card .cap {{ display:flex; justify-content:space-between; color:var(--faint); font-size:12px; margin-top:10px; letter-spacing:.04em; }}
  section {{ padding:34px 0; }}
  h2 {{ font-family:"New York","Songti SC","Noto Serif SC",Georgia,serif; font-size:clamp(24px,3vw,32px); margin:0 0 8px; }}
  .sub {{ color:var(--muted); margin:0 0 22px; max-width:760px; }}
  .features {{ display:grid; grid-template-columns:repeat(3,1fr); gap:14px; }}
  .feature {{ background:var(--surface); border:1px solid var(--line); border-radius:20px; padding:20px 20px 18px; }}
  .feature .ico {{ width:38px; height:38px; border-radius:12px; display:grid; place-items:center; background:rgba(233,166,92,.14); color:var(--amber); font-size:18px; margin-bottom:12px; font-weight:700; }}
  .feature h3 {{ margin:0 0 6px; font-size:16px; }}
  .feature p {{ margin:0; color:var(--muted); font-size:13.5px; }}
  .gallery-bar {{ display:flex; flex-wrap:wrap; align-items:center; gap:12px; margin:0 0 18px; }}
  .photo-tab {{ display:flex; align-items:center; gap:10px; padding:6px 14px 6px 6px; border-radius:999px; background:var(--raised); color:var(--text); border:1px solid var(--line); cursor:pointer; font-size:13px; font-weight:600; }}
  .photo-tab img {{ width:34px; height:34px; object-fit:cover; border-radius:50%; }}
  .photo-tab.is-active {{ background:var(--amber); color:#141416; border-color:transparent; }}
  .hint {{ color:var(--faint); font-size:12.5px; margin-left:auto; }}
  .grid {{ display:grid; grid-template-columns:repeat(4,1fr); gap:16px; }}
  .card {{ background:var(--surface); border:1px solid var(--line); border-radius:22px; padding:12px 12px 16px; transition:transform .2s ease, border-color .2s ease; }}
  .card:hover {{ transform:translateY(-3px); border-color:rgba(233,166,92,.35); }}
  .card-media {{ position:relative; border-radius:14px; overflow:hidden; aspect-ratio:4/3; background:#111; }}
  .card-media img {{ width:100%; height:100%; object-fit:cover; display:block; }}
  .badge {{ position:absolute; top:10px; left:10px; font-size:10.5px; font-weight:700; letter-spacing:.08em; padding:4px 9px; border-radius:999px; background:rgba(0,0,0,.52); color:#fff; backdrop-filter:blur(6px); }}
  .badge-alt {{ background:rgba(233,166,92,.92); color:#1b1408; }}
  .swatch {{ display:flex; height:16px; border-radius:8px; overflow:hidden; margin:12px 2px 10px; border:1px solid rgba(255,255,255,.06); }}
  .swatch span {{ flex:1; }}
  .card h3 {{ margin:0 0 3px; font-size:15px; letter-spacing:.01em; }}
  .card .tag {{ margin:0 0 8px; color:var(--muted); font-size:12.5px; min-height:36px; }}
  .card .meta {{ margin:0; color:var(--amber); font-size:11.5px; font-weight:600; line-height:1.45; }}
  .card .meta span {{ color:var(--faint); font-weight:500; }}
  .card-original {{ border-style:dashed; }}
  .pipeline {{ display:grid; grid-template-columns:repeat(6,1fr); gap:10px; margin-top:8px; }}
  .step {{ background:var(--surface); border:1px solid var(--line); border-radius:16px; padding:14px; position:relative; }}
  .step .n {{ color:var(--amber); font-size:11px; font-weight:700; letter-spacing:.14em; }}
  .step h4 {{ margin:4px 0 6px; font-size:14px; }}
  .step p {{ margin:0; color:var(--muted); font-size:12px; }}
  .split {{ display:grid; grid-template-columns:1.1fr .9fr; gap:26px; align-items:start; }}
  table {{ width:100%; border-collapse:collapse; font-size:13px; }}
  th, td {{ text-align:left; padding:9px 10px; border-bottom:1px solid var(--line); }}
  th {{ color:var(--faint); font-weight:600; font-size:12px; letter-spacing:.04em; }}
  td:first-child {{ color:var(--text); }}
  .note {{ background:var(--surface); border:1px solid var(--line); border-radius:18px; padding:18px 20px; color:var(--muted); font-size:13.5px; }}
  .note b {{ color:var(--text); }}
  ul.clean {{ margin:10px 0 0; padding-left:18px; color:var(--muted); font-size:13.5px; }}
  ul.clean li {{ margin:5px 0; }}
  footer {{ margin-top:26px; padding:30px 0 46px; border-top:1px solid var(--line); color:var(--faint); font-size:12.5px; }}
  footer b {{ color:var(--muted); }}
  @media (max-width:980px) {{ .hero-inner,.split {{ grid-template-columns:1fr; }} .features {{ grid-template-columns:repeat(2,1fr); }} .grid {{ grid-template-columns:repeat(2,1fr); }} .pipeline {{ grid-template-columns:repeat(3,1fr); }} }}
  @media (max-width:560px) {{ .features,.grid,.pipeline {{ grid-template-columns:1fr; }} .wrap {{ padding:0 16px; }} }}
</style>
</head>
<body>
<header class="hero">
  <div class="wrap hero-inner">
    <div>
      <div class="eyebrow">LumaFilm · 流光胶片</div>
      <h1>把 <em>spektrafilm</em> 的光谱胶片<br>装进 iPhone 相机与暗房</h1>
      <p class="lead">一款原生 iOS 相机与 LUT 编辑应用：实时取景叠加胶片 LUT，按下快门即完成「负片 → 相纸 → 扫描」渲染；也可以把任意照片带进暗房，细调光效、颗粒、光晕与裁剪。内置 {len(looks)} 枚由 spektrafilm 烘焙的 33³ 胶片 LUT。</p>
      <div class="chips">
        <span class="chip">iOS 17+ · SwiftUI</span>
        <span class="chip">AVFoundation + Core Image + Metal</span>
        <span class="chip"><b>{len(looks)}</b> 枚内置胶片</span>
        <span class="chip">自定义 .cube LUT</span>
        <span class="chip">零第三方依赖 · 完全离线</span>
        <span class="chip">GPLv3 开源</span>
      </div>
    </div>
    <div class="hero-card" aria-hidden="true">
      <div class="strip">
        <span style="background:#0f1418"></span><span style="background:#4a4360"></span><span style="background:#b9663f"></span>
        <span style="background:#e7b98a"></span><span style="background:#7aa3b5"></span><span style="background:#ece4d6"></span>
      </div>
      <div class="cap"><span>PORTRA 400 · 33³ · sRGB</span><span>spektrafilm @ {esc(manifest['spektrafilmCommit'][:7])}</span></div>
    </div>
  </div>
</header>

<main class="wrap">
  <section>
    <h2>应用能力</h2>
    <p class="sub">相机与暗房共用同一条 Core Image 渲染管线，确保取景器里看到的效果、编辑预览与最终导出的成片一致。</p>
    <div class="features">
      <div class="feature"><div class="ico">◎</div><h3>实时 LUT 取景</h3><p>AVFoundation 采集的每一帧经 Metal 渲染，实时套用当前胶片 LUT、曝光补偿、光效、颗粒与光晕；滑动底部胶片条即可换片。</p></div>
      <div class="feature"><div class="ico">✦</div><h3>{len(looks)} 枚光谱胶片</h3><p>Portra、Gold、Ultramax、Ektar、Pro 400H、C200、X-TRA、Vision3 系列，全部由 spektrafilm 按公开光谱数据烘焙为 sRGB LUT。</p></div>
      <div class="feature"><div class="ico">◐</div><h3>暗房全流程</h3><p>从相册或文件导入照片：胶片 LUT 与叠加强度、光效、色彩、颗粒 / 光晕 / 暗角、旋转翻转与居中裁剪，支持撤销重做与按住看原片。</p></div>
      <div class="feature"><div class="ico">❖</div><h3>自定义 .cube LUT</h3><p>导入 2–65 点的 3D LUT（含 DOMAIN_MIN / DOMAIN_MAX 自动重采样），可收藏、改名、删除，并在取景器与暗房中直接使用。</p></div>
      <div class="feature"><div class="ico">✎</div><h3>配方（Formula）</h3><p>把胶片、光效、色彩与质感保存为配方，一键套用到其他照片，或在相机取景时直接调用；通过 .lumafilm 文件导入导出分享。</p></div>
      <div class="feature"><div class="ico">▣</div><h3>本地与隐私</h3><p>不含任何网络请求代码；LUT、配方与设置只存本机；导出为 sRGB JPEG / HEIC / PNG，不写入位置信息。</p></div>
    </div>
  </section>

  <section id="gallery">
    <h2>内置胶片效果对照</h2>
    <p class="sub">以下画面由烘焙出的 .cube 直接作用于样张 sRGB 编码值生成（与 App 内 LUT 阶段一致，含每枚胶片的默认曝光微调；不含颗粒、光晕、暗角等后置效果）。点击右上角按钮可切换样张。</p>
    <div class="gallery-bar">
      {photo_buttons}
      <span class="hint">共 {len(looks)} 枚胶片 + 原片对照</span>
    </div>
    <div class="grid" id="grid">
      {original}
      {''.join(cards)}
    </div>
  </section>

  <section>
    <h2>渲染管线</h2>
    <p class="sub">同一套纯函数式管线（Core Image）驱动取景预览、暗房预览、LUT 缩略图与全分辨率导出；工作色彩空间为线性扩展 sRGB，LUT 在 sRGB 编码空间中以三线性插值应用。</p>
    <div class="pipeline">
      <div class="step"><div class="n">01</div><h4>几何</h4><p>顺时针旋转 90°、水平翻转、按画幅比例居中裁剪。</p></div>
      <div class="step"><div class="n">02</div><h4>曝光与色温</h4><p>线性光 EV 曝光补偿；色温 / 色调以通道增益实现。</p></div>
      <div class="step"><div class="n">03</div><h4>胶片 LUT</h4><p>主 LUT 按强度与输入混合，随后可叠加第二枚 LUT。</p></div>
      <div class="step"><div class="n">04</div><h4>影调与色彩</h4><p>对比度、高光回收、阴影提升、饱和度、自然饱和度、褪色与锐化。</p></div>
      <div class="step"><div class="n">05</div><h4>胶片质感</h4><p>高光阈值 → 高斯模糊 → 暖色叠加生成光晕；随机噪声柔化后以柔光混合生成颗粒。</p></div>
      <div class="step"><div class="n">06</div><h4>暗角与输出</h4><p>径向渐变正片叠底暗角，裁切到目标画幅后编码为 JPEG / HEIC / PNG。</p></div>
    </div>
  </section>

  <section>
    <h2>内置胶片清单与烘焙信息</h2>
    <div class="split">
      <div style="overflow-x:auto">
        <table>
          <thead><tr><th>胶片</th><th>类别</th><th>spektrafilm 负片</th><th>相纸 / 正片</th><th>默认曝光</th></tr></thead>
          <tbody>{look_rows}</tbody>
        </table>
      </div>
      <div class="note">
        <p style="margin-top:0"><b>烘焙来源</b>　spektrafilm <code>{esc(manifest['spektrafilmCommit'])}</code>（{esc(manifest['spektrafilmProject'])}），由 Andrea Volpato 开发。</p>
        <p><b>烘焙参数</b>　1-LUT 拓扑 · {manifest['resolution']}³ · sRGB → sRGB · 上游 spektrafilm LUT creator 默认曝光锚点（sRGB 输入 auto：白点落在胶片 +{manifest['stopsAboveMidgray']:.1f} 档，线性增益 {manifest['looks'][0]['bake'].get('inputGain', 1.0):.2f}），默认强度 1.0、曝光微调 0 EV。</p>
        <p><b>许可</b>　LUT 数据为 CC BY-SA 4.0；应用代码为 GPLv3。应用内附带完整许可文本与第三方声明。</p>
        <p style="margin-bottom:0"><b>说明</b>　LUT 是中性光谱渲染，不含风格化调色；颗粒、光晕、褪色、暗角由 App 在 LUT 之后叠加，因此同一枚胶片可通过配方衍生出不同气质。</p>
      </div>
    </div>
  </section>
</main>

<footer>
  <div class="wrap">
    <p><b>LumaFilm 流光胶片</b> · 胶片建模 powered by <a href="https://github.com/andreavolpato/spektrafilm">spektrafilm</a>（Andrea Volpato）· 相机与配方工作流参考 <a href="https://github.com/runzeni/SpektraCam">SpektraCam</a>。</p>
    <p>本页样张来自 Lorem Picsum（Unsplash Licence），仅用于文档展示，未随应用分发。</p>
  </div>
</footer>

<script>
  const photos = {photo_json};
  const tabs = document.querySelectorAll('.photo-tab');
  const shots = document.querySelectorAll('img.shot');
  tabs.forEach(tab => tab.addEventListener('click', () => {{
    const index = tab.dataset.photo;
    tabs.forEach(t => t.classList.toggle('is-active', t === tab));
    shots.forEach(img => {{
      const look = img.closest('.card').dataset.look || 'original';
      img.src = `looks/p${{index}}_${{look}}.jpg`;
    }});
  }}));
</script>
</body>
</html>
"""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--photos", default=str(ROOT / "research" / "samples"))
    ap.add_argument("--width", type=int, default=720)
    args = ap.parse_args()

    photos_arg = Path(args.photos)
    if photos_arg.is_dir():
        photos = [photos_arg / f"p{i}.jpg" for i in (1, 2, 3)]
    else:
        photos = [Path(p.strip()) for p in args.photos.split(",") if p.strip()]
    for photo in photos:
        if not photo.exists():
            raise SystemExit(f"missing sample photo {photo}")

    DOCS.mkdir(exist_ok=True)
    manifest, photo_entries = build_images(photos, width=args.width)
    html = build_html(manifest, photo_entries)
    out = DOCS / "preview.html"
    out.write_text(html, encoding="utf-8")
    print(f"[docs] wrote {out.relative_to(ROOT)} ({out.stat().st_size // 1024} KB)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
