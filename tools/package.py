"""Build the installable ZIP from a fixed list of public files."""

import argparse
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
APP = Path("apps/lua/lfm_hud")
PUBLIC = (
    "manifest.ini",
    "lfm_hud.lua",
    "lfm_core.lua",
    "lfm_elo.lua",
    "lfm_profile.lua",
    "lfm_rp.lua",
    "lfm_log.lua",
    ".env.example",
    "icon.jpg",
)


def build(private=False):
    template = (ROOT / APP / ".env.example").read_text(encoding="utf-8")
    settings = [line.strip() for line in template.splitlines()
                if line.strip() and not line.lstrip().startswith("#")]
    if settings != ["LFM_USER_ID="]:
        raise ValueError("The public template must contain only an empty LFM_USER_ID")
    if private and not (ROOT / APP / ".env").is_file():
        raise FileNotFoundError("Private build requires .env next to manifest.ini")
    output = ROOT / "dist" / ("lfm-hud-private.zip" if private else "lfm-hud.zip")
    output.parent.mkdir(exist_ok=True)
    with ZipFile(output, "w", compression=ZIP_DEFLATED) as archive:
        for name in PUBLIC + ((".env",) if private else ()):
            relative = APP / name
            archive.write(ROOT / relative, relative.as_posix())
    print(output.relative_to(ROOT))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--private", action="store_true", help="Include .env in a separate local ZIP")
    build(parser.parse_args().private)
