"""Compare saved spoken words and their speakers against independent text editions."""
import collections
import difflib
import hashlib
import json
from pathlib import Path
import re
import sys

# The indices below are zero-based paragraphs in these particular editions.
# Pin the inputs so a new edition cannot silently shift a manual annotation.
hashes = {
    "790.txt": "779c1aa1de9e8b00e04a30ee502758f24136e331919c8b13911068c02b37f648",
    "Earnest.pdf": "4a264c01a4acefb0f02524703ff30bb6839dc7e0c7e93578629cc283d616ec91",
    "844.txt": "1b8a58099bb1cdef6a845277a4bacf2f4a268702c165bde30124d4b5105d1851",
    "1513.txt": "5a2037a19e60cccb67b3f5fc93a12cb65c58694ce6a1dc61d0d67d0d2502b3b4",
    "2542.txt": "d72a481b08ca7ace73e8ca2087b2baec29fc00e0d6e493f5e877b12116bccf4f",
    "1756.txt": "5222a152ac25437fbe47d8aed83d43e23b3243e9ce2147fdfaacca9528591698",
}
starts = {790: 45, 844: 23, 1513: 24, 2542: 18, 1756: 26}
# Unlabelled spoken paragraphs after a stage action, or within a longer speech.
continuations = {
    790: {254,260,358,468,505,539,574,724,751,818,858},
    844: {394, 545},
    1513: {164,165,212,258,333,399,521,548,636,688,690,846,852,879,893,897,902,904,
           969,977,1008,1018,1021,1032,1049,1056,1058,1062,1068,1070},
    1756: {70,71,236,237},
    2542: set(),
}
# These lines have no conventional punctuation after the cue.
special = {
    (844,805): ("GWENDOLEN AND CECILY", "GWENDOLEN and CECILY"),
    (844,806): ("JACK AND ALGERNON", "JACK and ALGERNON"),
    (1756,229): ("VOITSKI","VOITSKI"),
    (1756,590): ("VOITSKI","VOITSKI"),
}

def words(s):
    return re.findall(r"[a-z0-9]+", s.lower().replace("æ","ae").replace("œ","oe"))

def reference(path, book):
    text = path.read_text().split("*** END")[0]
    paragraphs = re.split(r"\n\s*\n", text)
    speaker = None
    for i, p in enumerate(paragraphs):
        if i < starts[book] or p.startswith(("SCENE", "ACT ", "THE PROLOGUE")):
            continue
        if (book, i) in special:
            speaker, prefix = special[book,i]
            assert p.startswith(prefix)
            p = p[len(prefix):]
        elif i in continuations[book]:
            assert speaker
        elif book == 790:
            m = re.match(r"^((?:MRS?\. )?[A-Z -]+)\.\s+", p)
            if not m:
                continue
            speaker, p = m[1], p[m.end():]
        elif book == 1756:
            # The printed text doesn't specify who yawns in paragraph 644.
            if i == 644:
                speaker = "?"
            else:
                m = re.match(r"^(MARINA|ASTROFF|VOITSKI|SEREBRAKOFF|SONIA|TELEGIN|HELENA|MME\. VOITSKAYA|WORKMAN|VOICE OF THE WATCHMAN)\.\s+", p)
                if not m:
                    continue
                speaker, p = m[1], p[m.end():]
        else:
            m = re.match(r"^([A-Z ’]+)\.\s+",p)
            if not m:
                continue
            speaker, p = m[1], p[m.end():]
        # The PDF reads "to carried off", while the later text corrected the typo.
        # Preserve the PDF verbatim for rehearsal. Do not silently modernize it.
        if book == 844 and i == 282:
            assert "Ernest is carried off" in p
            p = p.replace("Ernest is carried off", "Ernest to carried off")
        for word in words(re.sub(r"\[[^\]]+\]", "", p)):
            yield word, speaker, i

def score(base, output, book):
    name = "Earnest.pdf" if book == 844 else f"{book}.txt"
    src = list(reference(base / f"{book}.txt", book))
    scenes = json.loads((output / (name+".json")).read_text())["scenes"]
    saved = []
    flags = 0
    cast = set()
    for scene in scenes:
        for line in scene["lines"]:
            flags += bool(line.get("needsReview"))
            if line.get("speaker"):
                names = [line["speaker"]] + line.get("partners", [])
                cast.update(names)
                label = " AND ".join(names)
                saved.extend((word, label, bool(line.get("needsReview"))) for word in words(line["text"]))
    compare = difflib.SequenceMatcher(None, [s[0] for s in src], [s[0] for s in saved], autojunk=False)
    counts = collections.Counter()
    issues = []
    for op, a, b, c, d in compare.get_opcodes():
        if op != "equal":
            counts["unmatched"] += b-a
            counts["extra"] += d-c
            issues.append((op,src[a][2] if a<len(src) else "end",b-a,d-c))
            continue
        for (_, role, para), (_, actual, flagged) in zip(src[a:b],saved[c:d]):
            if role == "?":
                counts["ambiguous" if flagged else "unflagged"] += 1
            elif role == actual:
                counts["matched"] += 1
            else:
                counts["wrong"] += 1
                if not issues or issues[-1] != (para, role, actual):
                    issues.append((para, role, actual))
    expected_cast = {actor for _, speakers, _ in src if speakers != "?" for actor in speakers.split(" AND ")}
    if cast != expected_cast:
        print("Unexpected or missing roles", sorted(cast ^ expected_cast))
        counts["cast_errors"] += 1
    if len(scenes) != {844:3,790:4,2542:3,1513:26,1756:4}[book]:
        counts["scene_count_errors"] += 1
    print(name, "scenes",len(scenes),"roles",len(cast),"reference words",len(src),"review rows",flags,dict(counts))
    if issues:
        print("First differences by paragraph", issues[:15])
    return counts

if __name__ == "__main__":
    base, out = map(Path,sys.argv[1:3])
    for file, digest in hashes.items():
        if hashlib.sha256((base/file).read_bytes()).hexdigest()!=digest:
            sys.exit(f"Unexpected edition of {file}")
    if sys.argv[2] == "--check-inputs":
        sys.exit(0)
    total = collections.Counter()
    for number in starts:
        total.update(score(base,out,number))
    print("Totals",dict(total))
    if total != {"matched":95949, "ambiguous":6}:
        sys.exit("Review required. The saved import differs from the reference.")
