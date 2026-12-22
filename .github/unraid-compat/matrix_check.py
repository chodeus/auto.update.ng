#!/usr/bin/env python3
"""ci.yml's Unraid matrix has the .plg's min, one release row per minor from it to the newest, and one for any newer release."""
import pathlib
import re
import sys

import yaml  # python3-yaml, installed by ci.yml: without it the check fails

# The one row form renovate.json's regex managers read: a row written another way is never moved
ROW = re.compile(r"^[ \t]*- \{unraid: '([^']+)', php: '([^']+)'(?:, row: '([^']+)')?\}", re.M)
FLOOR = re.compile(r'<PLUGIN\s[^>]*?\bmin\s*=\s*(["\'])((\d+)\.(\d+)\.\d+)\1')
RELEASE = re.compile(r'(\d+)\.(\d+)\.\d+')
# The pre-release form Renovate's allowedVersions takes for the 'newest tag' row
TAG = re.compile(r'(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z.]+)?')


def order(m):
    """Sort key of a TAG match: a pre-release sorts before its release."""
    return int(m[1]), int(m[2]), int(m[3]), not m[4]


def matrix_rows(ci):
    """The unraid job's matrix rows as GitHub reads them: (unraid, php, row label)."""
    node = yaml.safe_load(ci)
    for key in ('jobs', 'unraid', 'strategy', 'matrix', 'include'):
        node = node.get(key) if isinstance(node, dict) else None
    return [(str(r.get('unraid', '')), str(r.get('php', '')), str(r.get('row') or '')) for r in node or []
            if isinstance(r, dict)]


def include_text(ci):
    """The unraid job's matrix include list as written in ci.yml, or '' when it has none."""
    node = yaml.compose(ci)
    for key in ('jobs', 'unraid', 'strategy', 'matrix', 'include'):
        node = next((v for k, v in node.value if k.value == key), None) if isinstance(node, yaml.MappingNode) else None
    return ci[node.start_mark.index:node.end_mark.index] if node else ''


def form_problems(ci, rows):
    written = set(ROW.findall(include_text(ci)))
    return [f"row {version} is not written as - {{unraid: '...', php: '...'}}, the only form Renovate moves"
            for version, php, row in rows if (version, php, row) not in written]


def label_problems(rows, tags):
    out = [] if len(tags) == 1 else [f"ci.yml needs exactly one 'newest tag' row, not {len(tags)}"]
    # ci.yml runs any other label as a release row, which this check would not count
    return out + [f"row {version} has the label '{row}': 'newest tag' and 'min' are the only ones" for version, _, row in rows
                  if row and row not in ('newest tag', 'min')]


def min_problems(mins, least):
    # Renovate never moves a 'min' row, so only this check keeps it on the .plg's min
    out = [] if len(mins) == 1 else [f"ci.yml needs exactly one 'min' row, at the .plg's min {least}, not {len(mins)}"]
    return out + [f"the 'min' row {version} is not the .plg's min {least}" for version in mins if version != least]


def by_minor(releases):
    """Release rows by (major, minor), and a problem for each row that is not x.y.z."""
    minors, out = {}, []
    for version in releases:
        m = RELEASE.fullmatch(version)
        if m:
            minors.setdefault((int(m[1]), int(m[2])), []).append(version)
        else:
            out.append(f'release row {version} is not a release version x.y.z')
    return minors, out


def minor_problems(minors, floor):
    out = []
    for (major, minor), versions in sorted(minors.items()):
        if len(versions) > 1:
            out.append(f'Unraid {major}.{minor} has {len(versions)} release rows: {", ".join(versions)}')
        if (major, minor) < floor:
            out.append(f'release row {versions[0]} is below the .plg\'s min {floor[0]}.{floor[1]}')
    return out


def gap_problems(minors, tags, floor):
    # The newest tag proves releases too: every minor below its own, and its own when it is a later patch's beta (a
    # release as newest tag is named in tag_problems)
    needed = set(minors)
    for m in filter(None, map(TAG.fullmatch, tags)):
        major, last = int(m[1]), int(m[2]) - (0 if int(m[3]) and m[4] else 1)
        needed |= {(major, n) for n in range(last + 1) if (major, n) >= floor}
    out = []
    # From the min's own minor: a major with no rows at all still needs its first minor
    for major in range(floor[0], max(needed)[0] + 1):
        first = floor[1] if major == floor[0] else 0
        present = [n for m, n in minors if m == major]
        last = max([n for m, n in needed if m == major], default=first)
        missing = [f'{major}.{n}' for n in range(first, last + 1) if n not in present]
        out += [f'no release row for Unraid {v}, between the .plg\'s min and the newest row' for v in missing]
    return out


def tag_problems(minors, releases, tags):
    # The 'newest tag' row runs only betas and must not trail the release rows; a release it reaches needs a row
    top = max((v for v in releases if RELEASE.fullmatch(v)), key=lambda v: order(TAG.fullmatch(v)))
    out = []
    for tag in tags:
        m = TAG.fullmatch(tag)
        if not m:
            out.append(f"the 'newest tag' row {tag} is not a version x.y.z or x.y.z-<pre-release>")
        elif order(m) < order(TAG.fullmatch(top)):
            out.append(f"the 'newest tag' row names {tag}, older than the release row {top}")
        elif not m[4] and tag not in releases:
            fix = f'move the {m[1]}.{m[2]} row to it' if (int(m[1]), int(m[2])) in minors else 'give it a release row'
            out.append(f'Unraid {tag} is out: {fix}, with the PHP its release notes name')
    return out


def problems(ci, plg):
    floor = FLOOR.search(plg)
    if not floor:
        return ['auto.update.ng.plg names no min="x.y.z"']
    least, floor = floor[2], (int(floor[3]), int(floor[4]))
    rows = matrix_rows(ci)
    releases = [version for version, _, row in rows if not row]
    tags = [version for version, _, row in rows if row == 'newest tag']
    mins = [version for version, _, row in rows if row == 'min']
    minors, malformed = by_minor(releases)
    out = form_problems(ci, rows) + label_problems(rows, tags) + min_problems(mins, least) + malformed
    if not minors:
        return out + ['ci.yml has no Unraid release rows']
    return out + minor_problems(minors, floor) + gap_problems(minors, tags, floor) + tag_problems(minors, releases, tags)


if __name__ == '__main__':
    repo = pathlib.Path(__file__).resolve().parents[2]
    found = problems((repo / '.github/workflows/ci.yml').read_text(encoding='utf-8'), (repo / 'auto.update.ng.plg').read_text(encoding='utf-8'))
    print('\n'.join(found) or 'The Unraid matrix covers every minor from min to the newest row')
    sys.exit(1 if found else 0)
