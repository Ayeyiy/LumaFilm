"""Single source of truth for the built-in film looks shipped with LumaFilm.

Every look is baked from the spektrafilm spectral pipeline
(https://github.com/andreavolpato/spektrafilm, commit 3bb2c2d) by
Tools/bake_looks.py. The `film` / `print` slugs are spektrafilm profile names.

Only negative and cinema stocks are listed: the spektrafilm LUT creator bakes
the negative -> paper -> scan chain, which does not apply to reversal (slide)
films (those need the film scanned directly and are not part of this pack).
"""

from __future__ import annotations

from dataclasses import dataclass, asdict
from typing import Literal

Category = Literal["portrait", "everyday", "landscape", "cinema"]

# spektrafilm's bundle builder requires a print profile even for reversal films.
REVERSAL_PLACEHOLDER_PRINT = "kodak_portra_endura"

CATEGORY_LABELS = {
    "portrait": ("人像", "Portrait"),
    "everyday": ("日常", "Everyday"),
    "landscape": ("风光", "Landscape"),
    "cinema": ("电影", "Cinema"),
}


@dataclass(frozen=True)
class LookSpec:
    id: str                 # stable id used by the app + manifest
    name: str               # short stock name shown on the card
    brand: str              # "Kodak" / "Fujifilm"
    tagline_zh: str         # one-line mood description (Chinese)
    tagline_en: str
    film: str               # spektrafilm film profile slug
    print: str              # spektrafilm print profile slug (or reversal placeholder)
    category: Category
    kind: Literal["negative", "reversal", "cinema"]
    # Default in-app strength so the look lands where the bake intends.
    default_intensity: float = 1.0
    # No exposure trim: the baked LUT already uses spektrafilm's own default
    # sRGB anchor (``stops_above_midgray = "auto"`` -> 4.0, input gain 2.88),
    # exactly as the upstream LUT creator does with no overrides. The camera
    # screen's exposure slider remains available for per-shot trimming.
    default_exposure: float = 0.0

    def to_dict(self) -> dict:
        d = asdict(self)
        d["print"] = self.print if self.kind != "reversal" else None
        d["reversalPlaceholderPrint"] = REVERSAL_PLACEHOLDER_PRINT
        return d


LOOKS: tuple[LookSpec, ...] = (
    LookSpec(
        id="portra400", name="Portra 400", brand="Kodak",
        tagline_zh="暖阳下的柔和肤色，全能负片", tagline_en="Warm, forgiving colour negative",
        film="kodak_portra_400", print="kodak_portra_endura",
        category="portrait", kind="negative",
    ),
    LookSpec(
        id="portra160", name="Portra 160", brand="Kodak",
        tagline_zh="细腻低饱和，干净的人像底片", tagline_en="Fine-grained, low-saturation portrait film",
        film="kodak_portra_160", print="kodak_portra_endura",
        category="portrait", kind="negative",
    ),
    LookSpec(
        id="portra800", name="Portra 800", brand="Kodak",
        tagline_zh="弱光里的温柔颗粒与暖调", tagline_en="High-speed warmth for low light",
        film="kodak_portra_800", print="kodak_supra_endura",
        category="portrait", kind="negative",
    ),
    LookSpec(
        id="portra800push1", name="Portra 800 Push +1", brand="Kodak",
        tagline_zh="推片一档，夜色更浓、反差更强", tagline_en="Push-processed one stop for moody nights",
        film="kodak_portra_800_push1", print="kodak_supra_endura",
        category="portrait", kind="negative",
    ),
    LookSpec(
        id="gold200", name="Gold 200", brand="Kodak",
        tagline_zh="金色午后，怀旧的暖黄底色", tagline_en="Golden-hour nostalgia in a consumer film",
        film="kodak_gold_200", print="kodak_portra_endura",
        category="everyday", kind="negative",
    ),
    LookSpec(
        id="ultramax400", name="Ultramax 400", brand="Kodak",
        tagline_zh="高饱和街拍，阳光下的鲜活红蓝", tagline_en="Punchy, vivid everyday colour",
        film="kodak_ultramax_400", print="kodak_portra_endura",
        category="everyday", kind="negative",
    ),
    LookSpec(
        id="c200", name="C200", brand="Fujifilm",
        tagline_zh="清爽日光，带一点青绿的日常感", tagline_en="Fresh daylight with a cool green cast",
        film="fujifilm_c200", print="fujifilm_crystal_archive_typeii",
        category="everyday", kind="negative",
    ),
    LookSpec(
        id="pro400h", name="Pro 400H", brand="Fujifilm",
        tagline_zh="通透空气感，薄荷色调的旅拍底片", tagline_en="Airy pastel palette with mint highlights",
        film="fujifilm_pro_400h", print="fujifilm_crystal_archive_typeii",
        category="portrait", kind="negative",
    ),
    LookSpec(
        id="xtra400", name="Superia X-TRA 400", brand="Fujifilm",
        tagline_zh="街头粗颗粒，冷调都市色彩", tagline_en="Gritty street film with cool urban colour",
        film="fujifilm_xtra_400", print="fujifilm_crystal_archive_typeii",
        category="everyday", kind="negative",
    ),
    LookSpec(
        id="ektar100", name="Ektar 100", brand="Kodak",
        tagline_zh="世界最细腻的彩色负片，浓郁通透", tagline_en="Ultra-saturated, razor-fine colour negative",
        film="kodak_ektar_100", print="kodak_supra_endura",
        category="landscape", kind="negative",
    ),
    LookSpec(
        id="vision500t", name="Vision3 500T", brand="Kodak",
        tagline_zh="银幕夜色，钨丝平衡的电影负片", tagline_en="Tungsten cinema stock printed on Vision 2383",
        film="kodak_vision3_500t", print="kodak_2383",
        category="cinema", kind="cinema",
    ),
    LookSpec(
        id="vision250d", name="Vision3 250D", brand="Kodak",
        tagline_zh="日光电影感，柔和高光与青蓝阴影", tagline_en="Daylight cinema negative with teal-leaning shadows",
        film="kodak_vision3_250d", print="kodak_2383",
        category="cinema", kind="cinema",
    ),
    LookSpec(
        id="vision50d", name="Vision3 50D", brand="Kodak",
        tagline_zh="极细颗粒的日光电影底片，适合晴天", tagline_en="Fine-grain daylight cinema negative on Vision 2383",
        film="kodak_vision3_50d", print="kodak_2383",
        category="cinema", kind="cinema",
    ),
)

LOOK_BY_ID = {look.id: look for look in LOOKS}

if __name__ == "__main__":
    for look in LOOKS:
        print(f"{look.id:18s} {look.brand} {look.name:22s} {look.film} -> {look.print}")
