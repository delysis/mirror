"""Package Mirror's practice score, voice credits and matching Alba recordings."""

import hashlib
import pathlib
import re
import shutil


def stage(root: pathlib.Path, dest: pathlib.Path) -> int:
    """Write practice.tsv and Voice.txt beside Alba/*.wav. Return the cue count.

    Rows are UTF-8, tab-separated, LF-terminated, without a header. Each has
    chapter, cue title, caption, duration in ms, audio basename and visual stage.
    """
    resources = root / "Resources"
    score = (root / "Sources/Score.swift").read_text(encoding="utf-8")
    chapters = dict(re.findall(r'(\w+)="([^"]+)"', score.split("enum Chapter:")[1].split("var ")[0]))
    cues = []

    def add(chapter, title, text, seconds, effect="plain"):
        # Match Reader.filename so editing a caption cannot silently reuse audio.
        name = hashlib.sha256(text.encode("utf-8")).hexdigest()[:32] + ".wav"
        cues.append((chapters[chapter], title, text, str(int(float(seconds) * 1000)), name, effect))

    for line in score.splitlines():
        cue = re.search(r'Cue\(\.(\w+),"([^"]+)","([^"]+)",([0-9.]+)', line)
        pair = re.search(r'pair\("([^"]+)",\.\w+,"([^"]+)","([^"]+)"', line)
        if cue:
            effect = re.search(r',\.(down|up|posterior|anterior|rightward|leftward|turn|volume|widen|expand|whole|rest)\b', line)
            add(*cue.groups(), effect[1] if effect else "plain")
        if pair:
            add("release", pair[1], pair[2], 5.5)
            add("release", pair[1], pair[3], 16)

    expected = {row[4] for row in cues}
    available = {p.name for p in (resources / "Alba").glob("*.wav")}
    if expected != available or len(expected) != len(cues) or not cues:
        raise ValueError(f"Score and recordings disagree ({len(cues)} cues, {len(available)} WAVs, "
                         f"{len(expected - available)} missing, {len(available - expected)} unused)")
    alba = dest / "Alba"
    alba.mkdir(parents=True, exist_ok=True)
    for name in sorted(expected):
        shutil.copyfile(resources / "Alba" / name, alba / name)
    shutil.copyfile(resources / "Voice.txt", dest / "Voice.txt")
    # Explicit LF and UTF-8 preserve caption identity on Windows too.
    (dest / "practice.tsv").write_bytes("".join("\t".join(row) + "\n" for row in cues).encode("utf-8"))
    return len(cues)
