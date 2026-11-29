#!/usr/bin/env python3
"""Convert 4D .off files into the layout godot-4d imports as a PolyMesh4D.

Writes <name>_poly.off next to each input. The originals are never modified.

    python convert_off.py                      # the default shapes, current folder
    python convert_off.py path/to/folder       # the default shapes, another folder
    python convert_off.py a.off b.off          # specific files
    python convert_off.py --hull a.off         # ignore faces/cells, use vertices only
    python convert_off.py --max-cells 800      # fewer cells (default 2000, 0 = no limit)
    python convert_off.py --standard           # see "Tori" below
    python convert_off.py torisphere.off --shape torisphere   # see "Tori" below

Target layout (see model/off/off_document_4d.cpp in godot-4d):
    4OFF
    V F E C
    V lines:  x y z w
    F lines:  n v1 .. vn   [r g b]    (polygon, vertices in loop order)
    C lines:  m f1 .. fm   [r g b]    (3D boundary cell, made of faces)
The order of the first two faces of a cell sets which way its normal points.

How the input is read:
    cells that reference faces   -> cleaned up, colours kept
    "faces" that are tetrahedra  -> split into triangles and cells
    anything else                -> rebuilt as the convex hull of the vertices
                                    (needs numpy and scipy; colours are lost)
The hull rebuild only works for convex shapes.

Tori (file names containing torus, tori or tiger) are never hulled, which would
fill the hole. If their cells can't be used, the points are matched against a
torisphere, spheritorus, ditorus or tiger, and new cells are built on the shape
that matches, with its radii. If none match, nothing is written unless you add
--standard, which writes a standard torus of the same size instead.
--shape torisphere (a sphere thickened by a circle) or --shape spheritorus (a
circle thickened by a sphere) builds that shape even if the file's points form
the other one, reusing the radii and centre of the torus found in the file.

Too many cells: meshes over --max-cells are rebuilt more coarsely (hyperspheres
and tori on a regular grid, other convex shapes from a subset of their points).
Rebuilt meshes don't keep the file's colours.

Wireframes (.tres): a godot-4d ArrayWireMesh4D that draws a closed triangle
mesh, flat in W (for example a 3D model), can be converted too:
    python convert_off.py human.tres                  # writes human_poly.off
    python convert_off.py human.tres --thickness 40   # size along W
The triangles are recovered from the edges, and the solid is extruded along W.
The default thickness is the model's smallest width. Where the surface passes
through or touches itself, a few points are moved slightly, because the inside
can't be filled otherwise. Needs numpy and scipy.

Normals are pointed out of the solid, worked out from how the cells connect, so
this works with or without holes. --keep-orientation keeps the file's own.
"""

import argparse
import itertools
import math
import re
import sys
from collections import Counter
from pathlib import Path

DEFAULT_NAMES = (
    "cubinder.off",
    "duocylinder.off",
    "hypersphere.off",
    "sphereinder.off",
    "spherinder.off",  # the more common spelling
    "hypertorus.off",
    "torisphere.off",
)
OPTIONAL_NAMES = {"sphereinder.off", "spherinder.off"}  # only one is expected
EXTRA_NAMES = ("human.tres",)  # converted too if present in a folder
HOLED_NAME_PARTS = ("torus", "tori", "tiger")  # never replace these with a hull
DEFAULT_MAX_CELLS = 2000
TORUS_KINDS = ("torisphere", "spheritorus", "ditorus", "tiger")
# name: (cells along each grid direction, fewest allowed, direction wraps around?)
GRIDS = {
    "hypersphere": ((10, 10, 20), (3, 3, 4), (False, False, True)),
    "torisphere": ((10, 16, 12), (3, 4, 4), (False, True, True)),
    "spheritorus": ((24, 7, 12), (4, 3, 4), (True, False, True)),
    "ditorus": ((16, 12, 10), (4, 4, 4), (True, True, True)),
    "tiger": ((14, 14, 10), (4, 4, 4), (True, True, True)),
}
STANDARD_RADII = {  # (core radii..., tube radius), used by --standard
    "torisphere": (1.0, 0.4),
    "spheritorus": (1.0, 0.35),
    "ditorus": (2.0, 0.8, 0.3),
    "tiger": (1.0, 1.0, 0.4),
}

EPS = 1e-6  # relative to the size of the shape


class OffError(Exception):
    pass


class Unusable(Exception):
    """The faces/cells in the file can't be used as they are."""


# --------------------------------------------------------------------------
# Small 4D vector helpers
# --------------------------------------------------------------------------
def sub(a, b):
    return [x - y for x, y in zip(a, b)]


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def centroid(points):
    return [sum(c) / len(points) for c in zip(*points)]


def perpendicular(a, b, c):
    """Same formula and sign as Vector4D::perpendicular in godot-4d."""
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    cx, cy, cz, cw = c
    return [
        -ay * (bz * cw - bw * cz) + az * (by * cw - bw * cy) - aw * (by * cz - bz * cy),
        ax * (bz * cw - bw * cz) - az * (bx * cw - bw * cx) + aw * (bx * cz - bz * cx),
        -ax * (by * cw - bw * cy) + ay * (bx * cw - bw * cx) - aw * (bx * cy - by * cx),
        ax * (by * cz - bz * cy) - ay * (bx * cz - bz * cx) + az * (bx * cy - by * cx),
    ]


def affine_rank(points, tol, stop_at=4):
    """Dimension spanned by the points (Gram-Schmidt, farthest point first)."""
    residual = [sub(p, points[0]) for p in points[1:]]
    rank = 0
    while residual and rank < stop_at:
        best = max(residual, key=lambda v: dot(v, v))
        length = math.sqrt(dot(best, best))
        if length <= tol:
            break
        axis = [x / length for x in best]
        residual = [sub(v, [dot(v, axis) * x for x in axis]) for v in residual]
        rank += 1
    return rank


def shape_size(vertices):
    centre = centroid(vertices)
    return max(math.dist(v, centre) for v in vertices) or 1.0


def loop_edges(face):
    return [tuple(sorted((face[i], face[(i + 1) % len(face)]))) for i in range(len(face))]


# --------------------------------------------------------------------------
# Reading
# --------------------------------------------------------------------------
def read_off(path):
    """Return (vertices, counts, body_rows, rounding_step)."""
    rows = []
    for line in Path(path).read_text(encoding="utf-8-sig", errors="replace").splitlines():
        tokens = line.split("#", 1)[0].replace(",", " ").split()
        if tokens:
            rows.append(tokens)
    if not rows or not rows[0][0].upper().endswith("OFF"):
        raise OffError("not a text OFF file (the first line should be OFF / 4OFF / nOFF)")

    header = rows[0][0].upper()
    rest = rows[0][1:]
    rows = rows[1:]
    if rest:
        rows.insert(0, rest)
    try:
        if header.endswith("NOFF"):
            dim = int(rows[0][0])
            rows[0] = rows[0][1:]
            if not rows[0]:
                rows.pop(0)
            if dim != 4:
                raise OffError(f"file is {dim}-dimensional, expected 4")
        counts = [int(t) for t in rows[0]]
        n_vertices = counts[0]
        vertex_rows = rows[1 : 1 + n_vertices]
        if n_vertices < 5 or len(vertex_rows) < n_vertices:
            raise OffError("vertex list is missing, truncated or too small for a 4D shape")
        if any(len(r) < 4 for r in vertex_rows):
            raise OffError(
                "vertices have fewer than 4 coordinates, so this is a 3D file "
                "and there is no 4D shape to convert"
            )
        vertices = [[float(t) for t in r[:4]] for r in vertex_rows]
    except (ValueError, IndexError) as error:
        raise OffError(f"could not parse the file ({error})") from None
    if not all(math.isfinite(x) for v in vertices for x in v):
        raise OffError("a vertex coordinate is NaN or infinite")
    decimals = max(
        (len(t.lower().split("e")[0].partition(".")[2]) for r in vertex_rows for t in r[:4]),
        default=0,
    )
    rounding = 10.0**-decimals if decimals >= 3 else 0.0
    return vertices, counts, rows[1 + n_vertices :], rounding


def parse_element(row, limit):
    """'n i1 .. in [colour]' -> ([i1..in], [colour tokens])."""
    try:
        n = int(row[0])
        indices = [int(t) for t in row[1 : n + 1]]
    except ValueError:
        raise Unusable(f"bad face/cell line: {' '.join(row)}") from None
    if n < 1 or len(indices) != n or not all(0 <= i < limit for i in indices):
        raise Unusable(f"face/cell line has missing or out-of-range indices: {' '.join(row)}")
    return indices, row[n + 1 :]


def to_rgb(tokens):
    """OFF colour (0-255 ints or 0-1 floats) -> (r, g, b) in 0-255, or None."""
    if len(tokens) < 3:
        return None
    try:
        if any("." in t for t in tokens[:3]):
            values = [round(float(t) * 255) for t in tokens[:3]]
        else:
            values = [int(t) for t in tokens[:3]]
    except ValueError:
        return None
    return tuple(min(255, max(0, v)) for v in values)


def split_counts(counts, n_rows):
    """Work out (face count, cell count) from the size line."""
    candidates = []
    if len(counts) >= 4:
        candidates = [(counts[1], counts[3]), (counts[2], counts[3])]  # V F E C, V E F C
    elif len(counts) == 3:
        candidates = [(counts[1], counts[2]), (counts[1], 0)]  # V F C, V F E
    elif len(counts) == 2:
        candidates = [(counts[1], 0)]
    for faces, cells in candidates:
        if faces > 0 and faces + cells == n_rows:
            return faces, cells
    raise Unusable(f"the size line {counts} does not match the {n_rows} lines after the vertices")


# --------------------------------------------------------------------------
# Building the face/cell structure
# --------------------------------------------------------------------------
def from_file_structure(vertices, counts, body):
    """Return (faces, cells, face_colours, cell_colours, description)."""
    if not body:
        raise Unusable("the file only has vertices")
    n_faces, n_cells = split_counts(counts, len(body))
    parsed = [parse_element(r, len(vertices)) for r in body[:n_faces]]
    faces = [p[0] for p in parsed]

    if n_cells:
        cell_parsed = [parse_element(r, n_faces) for r in body[n_faces:]]
        return (
            faces,
            [p[0] for p in cell_parsed],
            [to_rgb(p[1]) for p in parsed],
            [to_rgb(p[1]) for p in cell_parsed],
            "kept the file's cells",
        )

    # No cells: maybe every "face" is really a tetrahedron. A few may be
    # collapsed (at poles); clean() removes those.
    tol = EPS * shape_size(vertices)
    if not all(len(f) == 4 for f in faces) or 2 * sum(
        affine_rank([vertices[i] for i in f], tol) == 3 for f in faces
    ) <= len(faces):
        raise Unusable("the file has no 3D cells")
    triangles, lookup, cells = [], {}, []
    for a, b, c, d in faces:
        cell = []
        for tri in ((a, b, c), (a, b, d), (a, c, d), (b, c, d)):
            key = frozenset(tri)
            if key not in lookup:
                lookup[key] = len(triangles)
                triangles.append(list(tri))
            cell.append(lookup[key])
        cells.append(cell)
    return (
        triangles,
        cells,
        [None] * len(triangles),
        [to_rgb(p[1]) for p in parsed],
        "split tetrahedra into triangles and cells",
    )


def clean(vertices, faces, cells, face_colours, cell_colours):
    """Weld duplicate points, drop collapsed faces/cells, check the result is closed."""
    tol = EPS * shape_size(vertices)

    # Weld vertices closer than tol (common at the poles of curved shapes).
    grid, points, remap = {}, [], []
    offsets = [(a, b, c, d) for a in (-1, 0, 1) for b in (-1, 0, 1)
               for c in (-1, 0, 1) for d in (-1, 0, 1)]
    for v in vertices:
        key = tuple(math.floor(x / tol) for x in v)
        found = next(
            (i for o in offsets
             for i in grid.get(tuple(k + j for k, j in zip(key, o)), ())
             if math.dist(points[i], v) <= tol),
            None,
        )
        if found is None:
            found = len(points)
            points.append(v)
            grid.setdefault(key, []).append(found)
        remap.append(found)

    new_faces, new_face_colours, face_map, seen = [], [], {}, {}
    for old, face in enumerate(faces):
        loop = []
        for i in face:
            if not loop or loop[-1] != remap[i]:
                loop.append(remap[i])
        while len(loop) > 1 and loop[0] == loop[-1]:
            loop.pop()
        if len(loop) < 3 or affine_rank([points[i] for i in loop], tol, 2) < 2:
            continue  # collapsed to a point or a line
        if len(set(loop)) != len(loop):
            raise Unusable("a face visits the same vertex twice")
        key = frozenset(loop)
        if key not in seen:
            seen[key] = len(new_faces)
            new_faces.append(loop)
            new_face_colours.append(face_colours[old])
        face_map[old] = seen[key]

    new_cells, new_cell_colours, seen_cells = [], [], set()
    for old, cell in enumerate(cells):
        ids = list(dict.fromkeys(face_map[f] for f in cell if f in face_map))
        used = {i for f in ids for i in new_faces[f]}
        if len(ids) < 4 or affine_rank([points[i] for i in used], tol, 3) < 3:
            continue  # collapsed cell
        if frozenset(ids) in seen_cells:
            continue
        edge_uses = Counter(e for f in ids for e in loop_edges(new_faces[f]))
        if any(n != 2 for n in edge_uses.values()):
            raise Unusable(
                f"cell {old} is not a closed polyhedron (cells may list vertices instead "
                "of faces, or face vertices may be out of loop order)"
            )
        seen_cells.add(frozenset(ids))
        new_cells.append(ids)
        new_cell_colours.append(cell_colours[old])

    face_uses = Counter(f for cell in new_cells for f in cell)
    if len(new_cells) < 5 or any(n != 2 for n in face_uses.values()):
        raise Unusable("the cells do not form a closed 4D surface")

    # Drop faces and vertices that nothing uses.
    keep_faces = sorted(face_uses)
    face_index = {old: new for new, old in enumerate(keep_faces)}
    keep_points = sorted({i for f in keep_faces for i in new_faces[f]})
    point_index = {old: new for new, old in enumerate(keep_points)}
    return (
        [points[i] for i in keep_points],
        [[point_index[i] for i in new_faces[f]] for f in keep_faces],
        [[face_index[f] for f in cell] for cell in new_cells],
        [new_face_colours[f] for f in keep_faces],
        new_cell_colours,
    )


def order_polygon(ids, pts, flat):
    """Boundary loop of a flat convex polygon in 4D (collinear points dropped)."""
    import numpy as np

    local = pts[ids] - pts[ids].mean(axis=0)
    plane = np.linalg.svd(local, full_matrices=False)[2][:2]
    xy = local @ plane.T
    order = sorted(range(len(ids)), key=lambda i: (xy[i, 0], xy[i, 1]))

    def half(sequence):
        chain = []
        for i in sequence:
            while len(chain) > 1:
                a, b = xy[chain[-1]] - xy[chain[-2]], xy[i] - xy[chain[-2]]
                # keep the corner only if it sticks out from the straight line
                if a[0] * b[1] - a[1] * b[0] > flat * np.linalg.norm(b):
                    break
                chain.pop()
            chain.append(i)
        return chain[:-1]

    return [ids[i] for i in half(order) + half(order[::-1])]


def from_convex_hull(vertices, rounding=0.0, forced=False):
    try:
        import numpy as np
        from scipy.spatial import ConvexHull
    except ImportError:
        raise OffError(
            "this file needs the convex hull rebuild: pip install numpy scipy"
        ) from None

    pts = np.array(vertices, dtype=float)
    size = shape_size(vertices)
    scaled = (pts - pts.mean(axis=0)) / size
    # How far off a hyperplane a point may be and still count as on it.
    flat = min(max(5e-6, 2 * rounding / size), 2e-3)
    try:
        hull = ConvexHull(scaled)
    except Exception as error:  # QhullError: flat or degenerate input
        first_line = (str(error).strip().splitlines() or [type(error).__name__])[0]
        raise OffError(f"could not build a 4D hull (is the shape flat?): {first_line}") from None

    # A convex surface keeps (almost) all of its points on the hull.
    normals, offsets = hull.equations[:, :4].T, hull.equations[:, 4]
    inner = sum(
        int(((scaled[i : i + 256] @ normals + offsets).max(axis=1) < -max(flat, 1e-3)).sum())
        for i in range(0, len(scaled), 256)
    )
    if not forced and inner > max(2, len(vertices) // 100):
        raise OffError(
            f"{inner} vertices are inside the convex hull, so the shape isn't convex and a "
            "hull would change it. The file needs 3D cells or tetrahedra "
            "(if the shape really is convex, run with --hull)"
        )

    # Qhull returns tetrahedra. Grow each cell outwards from its largest one,
    # taking in neighbours that lie in the same hyperplane.
    corners = scaled[hull.simplices]
    spans = corners[:, 1:] - corners[:, :1]
    volumes = np.linalg.det(spans @ spans.transpose(0, 2, 1))
    group = [-1] * len(hull.simplices)
    for seed in np.argsort(-volumes, kind="stable"):
        if group[seed] >= 0:
            continue
        group[seed] = int(seed)
        normal, offset = hull.equations[seed][:4], hull.equations[seed][4]
        stack = [int(seed)]
        while stack:
            for j in hull.neighbors[stack.pop()]:
                if group[j] < 0 and np.abs(corners[j] @ normal + offset).max() <= flat:
                    group[j] = int(seed)
                    stack.append(int(j))

    # The ridge between two different cells is (part of) a 2D face.
    ridges = {}
    for i, neighbours in enumerate(hull.neighbors):
        for k, j in enumerate(neighbours):
            a, b = group[i], group[int(j)]
            if a < b:
                shared = (int(v) for n, v in enumerate(hull.simplices[i]) if n != k)
                ridges.setdefault((a, b), set()).update(shared)

    faces, cell_map = [], {}
    for (a, b), ids in sorted(ridges.items()):
        ids = sorted(ids)
        if affine_rank([scaled[i].tolist() for i in ids], flat, 2) < 2:
            continue
        for cell in (a, b):
            cell_map.setdefault(cell, []).append(len(faces))
        faces.append(order_polygon(ids, scaled, flat))
    cells = [cell_map[c] for c in sorted(cell_map)]

    on_surface = {i for f in faces for i in f}
    note = "rebuilt as the convex hull of the vertices"
    if len(on_surface) < len(vertices):
        note += f" ({len(vertices) - len(on_surface)} inner or redundant vertices dropped)"
    return faces, cells, [None] * len(faces), [None] * len(cells), note


# --------------------------------------------------------------------------
# Recognising shapes, rebuilding them and reducing cell counts
# --------------------------------------------------------------------------
def import_numeric():
    try:
        import numpy as np
        from scipy.optimize import least_squares
        from scipy.spatial import ConvexHull
    except ImportError:
        raise OffError("this file needs numpy and scipy: pip install numpy scipy") from None
    return np, least_squares, ConvexHull


def surface_point(kind, u, v, w, radii):
    """Point on a shape for grid coordinates u, v, w in 0..1."""
    wraps = GRIDS[kind][2]
    a, b, c = (t * (2 if wrap else 1) * math.pi for t, wrap in zip((u, v, w), wraps))
    sin, cos = math.sin, math.cos
    r = radii[-1]
    if kind == "hypersphere":
        return (r * sin(a) * sin(b) * cos(c), r * sin(a) * sin(b) * sin(c),
                r * sin(a) * cos(b), r * cos(a))
    if kind == "torisphere":  # a 2-sphere, thickened by a circle
        s = radii[0] + r * cos(c)
        return (s * sin(a) * cos(b), s * sin(a) * sin(b), s * cos(a), r * sin(c))
    if kind == "spheritorus":  # a circle, thickened by a 2-sphere
        s = radii[0] + r * sin(b) * cos(c)
        return (s * cos(a), s * sin(a), r * sin(b) * sin(c), r * cos(b))
    if kind == "ditorus":  # a torus, thickened by a circle
        t = radii[1] + r * cos(c)
        s = radii[0] + t * cos(b)
        return (s * cos(a), s * sin(a), t * sin(b), r * sin(c))
    s, t = radii[0] + r * cos(c), radii[1] + r * sin(c)  # tiger
    return (s * cos(a), s * sin(a), t * cos(b), t * sin(b))


def tube_offsets(np, kind, q, core):
    """Offsets from a torus's core circle/sphere; their length is the tube radius."""
    a, b, c, d = q.T
    if kind == "torisphere":
        return np.stack([np.sqrt(a * a + b * b + c * c) - core[0], d], axis=1)
    if kind == "spheritorus":
        return np.stack([np.hypot(a, b) - core[0], c, d], axis=1)
    if kind == "ditorus":
        t = np.hypot(np.hypot(a, b) - core[0], c)
        return np.stack([t - core[1], d], axis=1)
    return np.stack([np.hypot(a, b) - core[0], np.hypot(c, d) - core[1]], axis=1)


def axis_orders(kind):
    """The distinct ways the file's x y z w can map onto the shape's own axes."""
    key = {
        "torisphere": lambda p: p[3],
        "spheritorus": lambda p: frozenset(p[:2]),
        "ditorus": lambda p: (frozenset(p[:2]), p[2]),
        "tiger": lambda p: frozenset((frozenset(p[:2]), frozenset(p[2:]))),
    }[kind]
    return list({key(p): p for p in itertools.permutations(range(4))}.values())


def fit_torus(points, rounding):
    """Find the torus the points lie on (or fill). Returns (kind, radii, axes, centre)."""
    np, least_squares, _ = import_numeric()
    pts = np.array(points, dtype=float)
    centre = (pts.max(axis=0) + pts.min(axis=0)) / 2
    size = np.linalg.norm(pts - centre, axis=1).max()
    if np.abs(centre).max() < 0.03 * size:
        centre = np.zeros(4)

    def middle(x):
        return (x.max() + x.min()) / 2

    best, best_score = None, None
    for kind in TORUS_KINDS:
        for order in axis_orders(kind):
            q = (pts - centre)[:, order]
            first = np.hypot(q[:, 0], q[:, 1])
            if kind == "torisphere":
                core = [middle(np.linalg.norm(q[:, :3], axis=1))]
            elif kind == "spheritorus":
                core = [middle(first)]
            elif kind == "ditorus":
                core = [middle(first)]
                core.append(middle(np.hypot(first - core[0], q[:, 2])))
            else:
                core = [middle(first), middle(np.hypot(q[:, 2], q[:, 3]))]
            offsets = tube_offsets(np, kind, q, core)
            r = np.linalg.norm(offsets, axis=1).max()
            spread = (offsets.max(axis=0) - offsets.min(axis=0)) / 2
            if r < 0.01 * size or spread.min() < 0.8 * r or spread.max() > 1.2 * r:
                continue  # the tube isn't round, or has no thickness

            outer = q[np.linalg.norm(offsets, axis=1) >= 0.9 * r]

            def error(p):  # p = centre shift, core radii, tube radius
                return np.linalg.norm(
                    tube_offsets(np, kind, outer - p[:4], p[4:-1]), axis=1
                ) - p[-1]

            # The centre guessed from the bounding box can be slightly off for
            # coarse files, so fit it too: once tightly, once starting loosely.
            start = [0.0] * 4 + [*core, r]
            for scales in ((0.002,), (0.05, 0.002)):
                fit = np.array(start, dtype=float)
                for scale in scales:
                    fit = least_squares(error, fit, loss="cauchy", f_scale=scale * start[-1]).x
                shift, core, radius = fit[:4], fit[4:-1], fit[-1]
                offsets = tube_offsets(np, kind, q - shift, core)
                miss = np.linalg.norm(offsets, axis=1) - radius
                tolerance = max(0.004 * radius, 3 * rounding)
                on = np.abs(miss) <= tolerance
                # Nothing may stick out, and enough points must lie right on the
                # surface, going all the way round the tube.
                if radius <= 0 or miss.max() > max(0.01 * radius, 3 * rounding):
                    continue
                if on.sum() < max(30, 0.02 * len(pts)):
                    continue
                around = offsets[on]
                if (around.max(axis=0) < 0.7 * radius).any() or (
                    around.min(axis=0) > -0.7 * radius
                ).any():
                    continue
                if kind in ("torisphere", "spheritorus"):
                    holed = core[0] > 1.02 * radius
                elif kind == "ditorus":
                    holed = core[1] > 1.02 * radius and core[0] > core[1] + 1.02 * radius
                else:
                    holed = min(core) > 1.02 * radius
                if not holed:
                    continue
                # The points must reach out along all four axes, both ways. This
                # rejects flat surfaces that only trace part of the shape.
                if kind == "torisphere":
                    reach = [core[0] + radius] * 3 + [radius]
                elif kind == "spheritorus":
                    reach = [core[0] + radius] * 2 + [radius] * 2
                elif kind == "ditorus":
                    outer_reach = core[0] + core[1] + radius
                    reach = [outer_reach] * 2 + [core[1] + radius, radius]
                else:
                    reach = [core[0] + radius] * 2 + [core[1] + radius] * 2
                used = q[on] - shift
                limit = 0.6 * np.array(reach)
                if (used.max(axis=0) < limit).any() or (used.min(axis=0) > -limit).any():
                    continue
                score = (int(on.sum()), -float(np.sqrt(np.mean(miss[on] ** 2))))
                if best_score is None or score > best_score:
                    best_score = score
                    middle_point = centre.copy()
                    middle_point[list(order)] += shift
                    best = (kind, [float(x) for x in (*core, radius)], order,
                            middle_point.tolist())
    return best


def fit_hypersphere(points):
    """Like fit_torus, for points spread all over one 3-sphere."""
    np, _, ConvexHull = import_numeric()
    pts = np.array(points, dtype=float)
    system = np.hstack([2 * pts, np.ones((len(pts), 1))])
    solution = np.linalg.lstsq(system, (pts**2).sum(axis=1), rcond=None)[0]
    centre = solution[:4]
    radius = math.sqrt(max(0.0, solution[4] + centre @ centre))
    if radius <= 0 or np.abs(np.linalg.norm(pts - centre, axis=1) - radius).max() > 0.01 * radius:
        return None
    # Duocylinders and spherinders also have all corners on a sphere, so make
    # sure the flat cells between the points stay close to it.
    try:
        equations = ConvexHull((pts - centre) / radius).equations
    except Exception:
        return None
    if (-equations[:, 4]).min() < 0.85:
        return None
    if np.abs(centre).max() < 0.01 * radius:
        centre = np.zeros(4)
    return "hypersphere", [radius], (0, 1, 2, 3), centre.tolist()


def grid_counts(kind, max_cells):
    base, fewest, _ = GRIDS[kind]
    scale = (max_cells / math.prod(base)) ** (1 / 3) if max_cells else 1.0
    counts = [max(low, round(n * scale)) for n, low in zip(base, fewest)]
    while max_cells and math.prod(counts) > max_cells:
        spare = [i for i in range(3) if counts[i] > fewest[i]]
        if not spare:
            break
        counts[max(spare, key=lambda i: counts[i] / base[i])] -= 1
    return counts


def build_shape(shape, max_cells):
    """Closed mesh with hexahedral cells (collapsed ones at poles) on a recognised shape."""
    kind, radii, order, centre = shape
    counts = grid_counts(kind, max_cells)
    ids, vertices = {}, []
    for spot in itertools.product(*(range(n + 1) for n in counts)):
        local = surface_point(kind, *(i / n for i, n in zip(spot, counts)), radii)
        point = list(centre)
        for axis, value in zip(order, local):
            point[axis] += value
        ids[spot] = len(vertices)
        vertices.append(point)

    faces, cells, seen = [], [], {}
    for base in itertools.product(*(range(n) for n in counts)):
        cell = []
        for axis in range(3):
            i, j = (a for a in range(3) if a != axis)
            for side in (0, 1):
                loop = []
                for di, dj in ((0, 0), (1, 0), (1, 1), (0, 1)):
                    spot = list(base)
                    spot[axis] += side
                    spot[i] += di
                    spot[j] += dj
                    loop.append(ids[tuple(spot)])
                if tuple(loop) not in seen:
                    seen[tuple(loop)] = len(faces)
                    faces.append(loop)
                cell.append(seen[tuple(loop)])
        cells.append(cell)
    # clean() welds the seams and poles and removes the collapsed faces.
    return clean(vertices, faces, cells, [None] * len(faces), [None] * len(cells))


def describe(shape):
    kind, radii, _, _ = shape
    return f"{kind} (radii {', '.join(f'{r:.4g}' for r in radii)})"


def rebuild_torus(source, vertices, counts, body, rounding, max_cells, standard, reason):
    """Mesh for a torus file whose own cells can't be used. Returns (mesh, note)."""
    shape = fit_torus(vertices, rounding)
    if shape:
        note = f"built new cells on the shape the points match: a {describe(shape)}"
        return build_shape(shape, max_cells), note + f"\n      because {reason}"

    name = source.stem.lower()
    kind = next((k for k in TORUS_KINDS if k in name), "ditorus")
    if not standard:
        sizes = dict(Counter(row[0] for row in body))
        raise OffError(
            f"{reason}, and the points don't match a torus this script knows, so nothing "
            f"was written.\n      File details: {len(vertices)} vertices, size line {counts}, "
            f"later lines by first number {sizes}.\n      Add --standard to write a standard "
            f"{kind} of the same size instead, or share the file so it can be supported."
        )
    centre = [(max(c) + min(c)) / 2 for c in zip(*vertices)]
    reach = max(math.dist(v, centre) for v in vertices)
    radii = STANDARD_RADII[kind]
    unit = build_shape((kind, list(radii), (0, 1, 2, 3), [0.0] * 4), max_cells)[0]
    scale = reach / max(math.hypot(*v) for v in unit)
    shape = (kind, [r * scale for r in radii], (0, 1, 2, 3), centre)
    note = (f"STANDARD SHAPE, not your geometry: a {describe(shape)} sized like the file"
            f"\n      because {reason} and the points don't match a known torus")
    return build_shape(shape, max_cells), note


def forced_shape(kind, vertices, rounding, max_cells):
    """--shape: a torus of the asked kind, sized like the torus in the file."""
    found = fit_torus(vertices, rounding)
    if not found or len(found[1]) != 2:
        raise OffError(
            "--shape takes its radii from the file, but the points don't match a "
            "torisphere or spheritorus, so nothing was written"
        )
    if found[0] == kind:
        shape = found
        note = f"built new cells on the shape the points match: a {describe(shape)}"
    else:
        shape = (kind, found[1], (0, 1, 2, 3), found[3])
        note = (f"built a {describe(shape)} because of --shape\n      NOT the file's "
                f"geometry: its points form a {found[0]}, whose radii and centre were reused")
    return build_shape(shape, max_cells), note


def thin_convex(vertices, max_cells, rounding):
    """Hull of an evenly spread subset of the points, as large as max_cells allows."""
    np, _, _ = import_numeric()
    pts = np.array(vertices, dtype=float)
    order = [0]  # farthest point sampling
    distance = ((pts - pts[0]) ** 2).sum(axis=1)
    while len(order) < len(pts):
        order.append(int(distance.argmax()))
        distance = np.minimum(distance, ((pts - pts[order[-1]]) ** 2).sum(axis=1))

    low, high, best = 5, len(pts), None
    while low <= high:
        count = (low + high) // 2
        subset = [vertices[i] for i in order[:count]]
        try:
            *structure, _ = from_convex_hull(subset, rounding, forced=True)
            mesh = clean(subset, *structure)
        except (OffError, Unusable):
            low = count + 1  # too few points to make a solid
            continue
        if len(mesh[2]) <= max_cells:
            best, low = mesh, count + 1
        else:
            high = count - 1
    return best


def reduce_cells(mesh, max_cells, holed, rounding):
    """Return (smaller mesh, note), or None if it can't be done safely."""
    vertices = mesh[0]
    shape = fit_torus(vertices, rounding) if holed else fit_hypersphere(vertices)
    if shape:
        return build_shape(shape, max_cells), f"rebuilt on a grid as a {describe(shape)}"
    if holed:
        return None
    try:
        from_convex_hull(vertices, rounding)  # raises if the shape isn't convex
    except OffError:
        return None
    smaller = thin_convex(vertices, max_cells, rounding)
    return (smaller, "convex hull of an evenly spread subset of the points") if smaller else None


# --------------------------------------------------------------------------
# Wireframe .tres files: recover the surface, fill it, extrude it along W
# --------------------------------------------------------------------------
def read_tres_wire(path):
    """Return (vertices, edges) from a godot-4d ArrayWireMesh4D text resource."""
    text = Path(path).read_text(encoding="utf-8-sig", errors="replace")
    kind = re.search(r'\[gd_resource[^\]]*?type="([^"]+)"', text)
    if not kind or kind[1] != "ArrayWireMesh4D":
        raise OffError(
            f"only ArrayWireMesh4D .tres files are supported, this one is "
            f"{kind[1] if kind else 'not a Godot text resource'}"
        )

    def array(names, packed):
        found = re.search(rf"^(?:{names}) = {packed}\(([^)]*)\)", text, re.MULTILINE)
        if not found or not found[1].strip():
            raise OffError(f"the file has no {names.split('|')[0]} list")
        try:
            return [float(t) for t in found[1].split(",")]
        except ValueError as error:
            raise OffError(f"could not parse the file ({error})") from None

    numbers = array("vertex_positions|vertices", "PackedVector4Array")
    ends = [int(x) for x in array("edge_indices", "PackedInt32Array")]
    if len(numbers) % 4 or len(ends) % 2 or not all(math.isfinite(x) for x in numbers):
        raise OffError("the vertex or edge list is damaged")
    vertices = [numbers[i : i + 4] for i in range(0, len(numbers), 4)]
    if not all(0 <= i < len(vertices) for i in ends):
        raise OffError("an edge refers to a vertex that doesn't exist")
    return vertices, list(zip(ends[::2], ends[1::2]))


def triangles_from_edges(edges):
    """The faces of a closed triangle mesh, given only its edges. Outward is not set."""
    near = {}
    for a, b in edges:
        if a != b:
            near.setdefault(a, set()).add(b)
            near.setdefault(b, set()).add(a)
    triangles = sorted({tuple(sorted((a, b, c)))
                        for a in near for b in near[a] for c in near[a] & near[b]})
    uses = Counter(e for t in triangles for e in loop_edges(t))
    wrong = sum(uses[(a, b)] != 2 for a in near for b in near[a] if a < b)
    if not triangles or wrong:
        raise OffError(
            f"the edges don't describe a closed triangle mesh ({wrong} edges don't border "
            "exactly two triangles), so the faces can't be recovered"
        )
    return triangles


def outward_triangles(np, pts, triangles):
    """Wind every triangle anticlockwise as seen from outside."""
    signs, groups = propagate_triangles(triangles)
    if len(groups) != 1:
        raise OffError("the mesh is in separate pieces, which isn't supported")
    wound = [t if signs[i] > 0 else (t[0], t[2], t[1]) for i, t in enumerate(triangles)]
    corners = pts[np.array(wound)] - pts.mean(axis=0)
    if np.linalg.det(corners).sum() < 0:
        wound = [(a, c, b) for a, b, c in wound]
    return wound


def propagate_triangles(triangles):
    crossings = {}
    for i, (a, b, c) in enumerate(triangles):
        for u, v in ((a, b), (b, c), (c, a)):
            crossings.setdefault((min(u, v), max(u, v)), []).append((i, 1 if u < v else -1))
    links = {i: [] for i in range(len(triangles))}
    for (i, way_i), (j, way_j) in crossings.values():
        links[i].append((j, -way_i * way_j))
        links[j].append((i, -way_i * way_j))
    return propagate(links)


def crossings(np, pts, tris, first, second):
    """How many edges of the triangles `first` pierce the triangles `second`."""
    total = 0
    for start in range(0, len(first), 128):
        a_tri, b_tri = tris[first[start : start + 128]], tris[second]
        corner = pts[b_tri[:, 0]][None]
        e1 = pts[b_tri[:, 1]][None] - corner
        e2 = pts[b_tri[:, 2]][None] - corner
        shared = (a_tri[:, None, :, None] == b_tri[None, :, None, :]).sum((-1, -2))
        for k in range(3):
            a, b = a_tri[:, k], a_tri[:, (k + 1) % 3]
            origin = pts[a][:, None]
            way = pts[b][:, None] - origin
            h = np.cross(way, e2)
            det = (e1 * h).sum(-1)
            ok = np.abs(det) > 1e-12 * np.linalg.norm(way, axis=-1) * np.linalg.norm(
                np.cross(e1, e2), axis=-1)
            det = np.where(ok, det, 1.0)
            from_corner = origin - corner
            u = (from_corner * h).sum(-1) / det
            q = np.cross(from_corner, e1)
            v = (way * q).sum(-1) / det
            t = (e2 * q).sum(-1) / det
            hit = ok & (t > 1e-7) & (t < 1 - 1e-7) & (u > -1e-7) & (v > -1e-7) & (u + v < 1 + 1e-7)
            hit &= ~((a[:, None, None] == b_tri[None]).any(-1) | (b[:, None, None] == b_tri[None]).any(-1))
            total += int((hit & (shared < 2)).sum())
    return total


def separate_surface(np, pts, triangles, seed=0):
    """Move a few points slightly until the surface neither crosses nor touches itself.

    Returns (points, {vertex: distance moved})."""
    tris = np.array(triangles)
    every = np.arange(len(tris))
    size = float(np.ptp(pts, axis=0).max())
    close = 0.001 * size

    def touching(points, vertex):
        """Other points sitting (almost) on top of this one."""
        return int((np.linalg.norm(points - points[vertex], axis=1) < close).sum()) - 1

    def problems(points):
        return (crossings(np, points, tris, every, every)
                + sum(touching(points, v) for v in range(len(points))))

    left = problems(pts)
    if not left:
        return pts, {}
    original, pts = pts, pts.copy()
    rng = np.random.default_rng(seed)
    for step in (0.0015, 0.003, 0.006, 0.009, 0.012, 0.016, 0.022, 0.03):
        improved = True
        while left and improved:
            improved = False
            for vertex in sorted({int(v) for v in tris.ravel()}):
                mine = every[(tris == vertex).any(axis=1)]
                others = np.setdiff1d(every, mine)

                def local(points):
                    return (crossings(np, points, tris, mine, every)
                            + crossings(np, points, tris, others, mine)
                            + touching(points, vertex))

                best = local(pts)
                if not best:
                    continue
                for way in rng.normal(size=(60, 3)):
                    trial = pts.copy()
                    trial[vertex] += way / np.linalg.norm(way) * step * size
                    count = local(trial)
                    if count < best:
                        pts, improved = trial, True
                        left = problems(pts)
                        break
                if not left:
                    break
        if not left:
            moved = np.linalg.norm(pts - original, axis=1)
            return pts, {int(i): float(moved[i]) for i in np.nonzero(moved)[0]}
    raise OffError("the surface passes through itself too deeply to repair automatically; "
                   "fix the overlapping parts in the model")


def fill_solid(np, linprog, surface_points, triangles, jitter):
    """Cut the inside of a closed triangle surface into tetrahedra.

    Works inwards from the surface, taking one tetrahedron at a time off the
    remaining space, and adds interior points where it gets stuck.
    Returns (points, tetrahedra), or None if this attempt didn't finish."""
    points = [list(map(float, p)) for p in surface_points]
    size = float(np.ptp(surface_points, axis=0).max())
    front = {frozenset(t): tuple(t) for t in triangles}  # boundary of what is left
    tets = []
    corner_sets = list(itertools.combinations(range(4), 3))
    edge_pairs = list(itertools.combinations(range(4), 2))

    def quality(tet):
        """Signed smallest height over longest edge (0 = flat)."""
        volume = np.dot(np.cross(tet[1] - tet[0], tet[2] - tet[0]), tet[3] - tet[0])
        edge = max(np.linalg.norm(tet[i] - tet[j]) for i, j in edge_pairs)
        area = max(np.linalg.norm(np.cross(tet[j] - tet[i], tet[k] - tet[i]))
                   for i, j, k in corner_sets)
        return volume / (area * edge) if area * edge else 0.0

    def tet_faces(a, b, c, d):
        # (a, b, c) faces out of the remaining space, d lies inside it
        return [(a, b, c), (a, d, b), (b, d, c), (c, d, a)]

    def intersects(tet, tris):
        """Separating axis test: does any triangle enter the (slightly shrunk) tetrahedron?"""
        s = tet.mean(0) + (tet - tet.mean(0)) * (1 - 1e-6)
        near = (tris.min(1) <= s.max(0)).all(1) & (tris.max(1) >= s.min(0)).all(1)
        t = tris[near]
        if not len(t):
            return False
        n = len(t)
        edges = np.array([s[j] - s[i] for i, j in edge_pairs])
        normals = np.array([np.cross(s[j] - s[i], s[k] - s[i]) for i, j, k in corner_sets])
        sides = np.stack([t[:, 1] - t[:, 0], t[:, 2] - t[:, 1], t[:, 0] - t[:, 2]], 1)
        axes = np.concatenate([
            np.broadcast_to(normals, (n, 4, 3)),
            np.cross(sides[:, 0], sides[:, 1])[:, None],
            np.cross(edges[None, :, None, :], sides[:, None, :, :]).reshape(n, 18, 3),
        ], 1)
        length = np.linalg.norm(axes, axis=2, keepdims=True)
        axes = axes / np.maximum(length, 1e-30)
        a = np.einsum("nka,ia->nki", axes, s)
        b = np.einsum("nka,nia->nki", axes, t)
        gap = 1e-9 * size
        apart = ((a.max(2) < b.min(2) + gap) | (b.max(2) < a.min(2) + gap)) & (length[..., 0] > 1e-12)
        return bool((~apart.any(1)).any())

    def usable(face, d, pts, tris, on_front):
        """The faces of tetrahedron face+d if it can be removed, else None."""
        a, b, c = face
        tet = pts[[a, b, c, d]]
        if -quality(tet) < 3e-4:
            return None
        sides = tet_faces(a, b, c, d)
        for g in sides[1:]:
            old = front.get(frozenset(g))
            if old and old not in (g, g[1:] + g[:1], g[2:] + g[:2]):
                return None  # the tetrahedron is on the wrong side of that face
        others = on_front[~np.isin(on_front, (a, b, c, d))]
        if len(others):
            weights = np.linalg.solve((tet[1:] - tet[0]).T, (pts[others] - tet[0]).T).T
            weights = np.column_stack([1 - weights.sum(1), weights])
            if (weights.min(1) > -1e-7).any():
                return None  # another point is inside it or on it
        if intersects(tet, tris):
            return None
        for g in sides[1:]:  # a new face may not overlap a boundary face in its plane
            if frozenset(g) in front:
                continue
            o = pts[list(g)]
            normal = np.cross(o[1] - o[0], o[2] - o[0])
            normal /= np.linalg.norm(normal)
            for u in tris[(np.abs((tris - o[0]) @ normal) < 1e-7 * size).all(1)]:
                apart = False
                for first, second in ((o, u), (u, o)):
                    for k in range(3):
                        axis = np.cross(normal, first[(k + 1) % 3] - first[k])
                        axis /= np.linalg.norm(axis) or 1.0
                        p, q = first @ axis, second @ axis
                        if p.max() <= q.min() + 1e-7 * size or q.max() <= p.min() + 1e-7 * size:
                            apart = True
                if not apart:
                    return None
        return sides

    def remove(sides):
        tets.append((*sides[0], sides[1][1]))
        for g in sides:
            if front.pop(frozenset(g), None) is None:
                front[frozenset(g)] = (g[0], g[2], g[1])

    def close_pocket(pts, tris):
        """If a separate piece of the front can all be seen from one point, finish it."""
        owners = {}
        for key, g in front.items():
            for edge in loop_edges(g):
                owners.setdefault(edge, []).append(key)
        seen = set()
        for start in list(front):
            if start in seen:
                continue
            seen.add(start)
            piece = [start]
            for key in piece:
                for edge in loop_edges(front[key]):
                    for other in owners[edge]:
                        if other not in seen:
                            seen.add(other)
                            piece.append(other)
            if len(piece) > 120:
                continue
            faces = [front[key] for key in piece]
            way = Counter()
            for g in faces:
                for a, b in zip(g, g[1:] + g[:1]):
                    way[(min(a, b), max(a, b))] += 1 if a < b else -1
            if any(way.values()):
                continue
            o = pts[np.array(faces)]
            normals = np.cross(o[:, 1] - o[:, 0], o[:, 2] - o[:, 0])
            normals /= np.linalg.norm(normals, axis=1)[:, None]
            found = linprog(  # the point deepest behind every face
                [0, 0, 0, -1], A_ub=np.column_stack([normals, np.ones(len(normals))]),
                b_ub=(normals * o[:, 0]).sum(1), bounds=[(None, None)] * 3 + [(None, size)])
            if found.status or found.x[3] < 1e-4 * size:
                continue
            extended = np.vstack([pts, found.x[:3]])
            new = [(*g, len(points)) for g in faces]
            if any(-quality(extended[list(t)]) < 3e-4 or intersects(extended[list(t)], tris)
                   for t in new):
                continue
            points.append([float(x) for x in found.x[:3]])
            for key in piece:
                del front[key]
            tets.extend(new)
            return True
        return False

    limit = 4 * len(triangles) + 100
    allowed = len(triangles) // 8 + 20  # added points; more means this attempt is lost
    while front:
        if len(tets) > limit or len(points) - len(surface_points) > allowed:
            return None
        pts = np.array(points)
        boundary = np.array(list(front.values()))
        tris = pts[boundary]
        if close_pocket(pts, tris):
            continue
        on_front = np.unique(boundary)

        across = {}
        for g in front.values():
            for k in range(3):
                edge = (min(g[k], g[k - 1]), max(g[k], g[k - 1]))
                across.setdefault(edge, set()).update(g)
        options = {}
        for g in front.values():
            for edge in loop_edges(g):
                for d in sorted(across[edge] - set(g)):
                    options.setdefault(frozenset((*g, d)), (g, d))

        def rank(option):
            face, d = option
            q = quality(pts[[*face, d]])
            closed = sum(frozenset(g) in front for g in tet_faces(*face, d))
            bonus = 1 if -q > 0.03 else -1 if -q < 0.005 else 0
            return (-(closed + bonus), q * (1 + jitter.random() * jitter.spread))

        chosen = None
        for face, d in sorted(options.values(), key=rank):
            chosen = usable(face, d, pts, tris, on_front)
            if chosen:
                break
        if not chosen:  # reach further, then add a point just inside a face
            areas = np.linalg.norm(np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0]), axis=1)
            by_size = [tuple(int(x) for x in boundary[i]) for i in np.argsort(-areas, kind="stable")]
            for face in by_size:
                middle = pts[list(face)].mean(0)
                for d in sorted(set(on_front.tolist()) - set(face),
                                key=lambda d: np.linalg.norm(pts[d] - middle))[:12]:
                    chosen = usable(face, d, pts, tris, on_front)
                    if chosen:
                        break
                if chosen:
                    break
        if not chosen:
            for face in by_size:
                a, b, c = pts[list(face)]
                normal = np.cross(b - a, c - a)
                area = np.linalg.norm(normal)
                for depth in (0.6, 0.3, 0.12, 0.05, 0.02, 0.008):
                    inner = (a + b + c) / 3 - normal / area * depth * math.sqrt(area)
                    chosen = usable(face, len(points), np.vstack([pts, inner]), tris, on_front)
                    if chosen:
                        points.append([float(x) for x in inner])
                        break
                if chosen:
                    break
        if not chosen:
            return None
        remove(chosen)
    return points, tets


def extrude(points, triangles, tets, w, thickness):
    """Closed 4D surface of (solid) x (W interval): two filled ends and a prism per triangle."""
    n = len(points)
    vertices = [[*p, w + side * thickness / 2] for side in (-1, 1) for p in points]
    faces, lookup, cells = [], {}, []

    def face(loop):
        key = frozenset(loop)
        if key not in lookup:
            lookup[key] = len(faces)
            faces.append(list(loop))
        return lookup[key]

    for layer in (0, n):
        for tet in tets:
            cells.append([face([layer + i for i in tri]) for tri in itertools.combinations(tet, 3)])
    for tri in triangles:
        cell = [face(list(tri)), face([n + i for i in tri])]
        cell += [face([a, b, n + b, n + a]) for a, b in zip(tri, tri[1:] + tri[:1])]
        cells.append(cell)
    return vertices, faces, cells


class Jitter:
    """Tie breaking for retries; the first attempt uses none."""

    def __init__(self, attempt):
        import random

        self.spread = 0.35 * attempt
        self.random = random.Random(attempt).random


def convert_tres(source, thickness=None, max_cells=DEFAULT_MAX_CELLS):
    try:
        import numpy as np
        from scipy.optimize import linprog
    except ImportError:
        raise OffError("converting a .tres file needs numpy and scipy: "
                       "pip install numpy scipy") from None
    vertices, edges = read_tres_wire(source)
    if len(vertices) < 4:
        raise OffError("the mesh has too few vertices to be a solid")
    size = shape_size(vertices)
    w = [v[3] for v in vertices]
    if max(w) - min(w) > EPS * size:
        raise OffError("the wireframe already extends along W; only wireframes that are flat "
                       "in W (3D models) are supported")
    w = (max(w) + min(w)) / 2
    triangles = triangles_from_edges(edges)
    used = sorted({i for t in triangles for i in t})
    used.sort(key=lambda i: vertices[i])  # same result whatever order the file uses
    index = {old: new for new, old in enumerate(used)}
    pts = np.array([vertices[i][:3] for i in used], dtype=float)
    triangles = sorted(tuple(sorted(index[i] for i in t)) for t in triangles)
    widths = np.ptp(pts, axis=0)
    if widths.min() <= EPS * size:
        raise OffError("the model is flat in 3D, so there is no inside to extrude")
    if thickness is None:
        thickness = float(widths.min())

    print(f"      {source.name}: filling a {len(triangles)} triangle model, "
          "this can take a minute...", flush=True)
    wound = outward_triangles(np, pts, triangles)
    filled = None
    # A different repair or tie break gets round the places where filling gets stuck.
    for seed, attempt in itertools.product(range(4), range(2)):
        if attempt == 0:
            repaired, moved = separate_surface(np, pts, wound, seed)
            triangles = outward_triangles(np, repaired, triangles)
        filled = fill_solid(np, linprog, repaired, triangles, Jitter(attempt))
        if filled:
            break
    if not filled:
        raise OffError("couldn't fill the inside of this model with tetrahedra, so nothing "
                       "was written")
    pts, (points, tets) = repaired, filled

    wanted = abs(float(np.linalg.det(pts[np.array(triangles)]).sum())) / 6
    p = np.array(points)[np.array(tets)]
    got = float(np.abs(np.linalg.det(p[:, 1:] - p[:, :1])).sum()) / 6
    if abs(got - wanted) > 1e-6 * wanted:
        raise OffError(f"the filled volume ({got:.6g}) doesn't match the model ({wanted:.6g}), "
                       "so nothing was written")

    vertices, faces, cells = extrude(points, triangles, tets, w, thickness)
    vertices, faces, cells, face_colours, cell_colours = clean(
        vertices, faces, cells, [None] * len(faces), [None] * len(cells))
    if len(cells) != 2 * len(tets) + len(triangles):
        raise OffError("some cells came out flat, so nothing was written; try another --thickness")
    orient(vertices, faces, cells, False)
    target = source.with_name(source.stem + "_poly.off")
    n_edges = write_off(target, vertices, faces, cells, face_colours, cell_colours)
    print(f"OK    {source.name} -> {target.name}: {len(vertices)} vertices, "
          f"{len(faces)} faces, {n_edges} edges, {len(cells)} cells")
    print(f"      recovered {len(triangles)} triangles from the wireframe and extruded the solid "
          f"{thickness:.4g} units along W")
    if moved:
        print(f"      moved {len(moved)} points (at most {max(moved.values()):.3g} units) where "
              "the surface passed through or touched itself")
    if max_cells and len(cells) > max_cells:
        print(f"      WARNING: {len(cells)} cells is over {max_cells}; wireframe models "
              "aren't reduced, so simplify the model if Godot is slow")


# --------------------------------------------------------------------------
# Orientation and writing
# --------------------------------------------------------------------------
def godot_normal(vertices, face_a, face_b):
    """Normal PolyMesh4D derives for a cell whose first two faces are a and b."""
    edges_a, edges_b = loop_edges(face_a), loop_edges(face_b)
    for i, edge in enumerate(edges_a):
        if edge in edges_b:
            j = edges_b.index(edge)
            p = vertices[face_a[(i + 2) % len(face_a)]]
            q = vertices[face_b[(j + 2) % len(face_b)]]
            lo, hi = vertices[edge[0]], vertices[edge[1]]
            return perpendicular(sub(lo, p), sub(hi, p), sub(q, p))
    return None  # the faces don't share an edge


def propagate(links):
    """Sign every node so that sign[b] == sign[a] * relation for each link.

    Returns (signs, connected groups)."""
    signs, groups = {}, []
    for start in links:
        if start in signs:
            continue
        signs[start] = 1
        group = [start]
        for node in group:  # the list grows while we walk it
            for other, relation in links[node]:
                if other not in signs:
                    signs[other] = signs[node] * relation
                    group.append(other)
                elif signs[other] != signs[node] * relation:
                    raise OffError("the surface can't be oriented (twisted or pinched cells)")
        groups.append(group)
    return signs, groups


def face_signs(faces, cell):
    """+1/-1 per face so neighbours run along their shared edge in opposite directions."""
    crossings = {}
    for f in cell:
        loop = faces[f]
        for a, b in zip(loop, loop[1:] + loop[:1]):
            crossings.setdefault((min(a, b), max(a, b)), []).append((f, 1 if a < b else -1))
    links = {f: [] for f in cell}
    for (f, way_f), (g, way_g) in crossings.values():
        links[f].append((g, -way_f * way_g))
        links[g].append((f, -way_f * way_g))
    signs, groups = propagate(links)
    if len(groups) != 1:
        raise OffError("a cell is made of separate pieces, which isn't supported")
    return signs


def outward_normals(vertices, faces, cells):
    """Return (outward normal per cell, number of separate surfaces).

    Neighbouring cells must induce opposite directions on their shared face; that
    fixes all cells relative to each other. The sign of the enclosed 4D volume
    then says which way is out. No convexity is assumed."""
    local = [face_signs(faces, cell) for cell in cells]
    owners = {}
    for c, cell in enumerate(cells):
        for f in cell:
            owners.setdefault(f, []).append(c)
    links = {c: [] for c in range(len(cells))}
    for f, (a, b) in owners.items():
        relation = -local[a][f] * local[b][f]
        links[a].append((b, relation))
        links[b].append((a, relation))
    cell_signs, groups = propagate(links)

    middle = centroid(vertices)
    normals, volumes = [], []
    for c, cell in enumerate(cells):
        apex = centroid([vertices[i] for i in {i for f in cell for i in faces[f]}])
        total = [0.0] * 4
        for f in cell:
            p = [sub(vertices[i], apex) for i in faces[f]]
            for k in range(1, len(p) - 1):
                n = perpendicular(p[0], p[k], p[k + 1])
                total = [t + cell_signs[c] * local[c][f] * x for t, x in zip(total, n)]
        normals.append(total)
        volumes.append(dot(sub(apex, middle), total))
    for group in groups:
        if sum(volumes[c] for c in group) < 0:
            for c in group:
                normals[c] = [-x for x in normals[c]]
    return normals, len(groups)


def orient(vertices, faces, cells, keep_orientation):
    """Put a well-shaped pair of adjacent faces first, in the order giving an outward normal.

    Returns the number of separate surfaces."""
    normals, pieces = outward_normals(vertices, faces, cells)
    for number, cell in enumerate(cells):
        outward = normals[number]
        if keep_orientation:
            original = godot_normal(vertices, faces[cell[0]], faces[cell[1]])
            if original and math.sqrt(dot(original, original)) > 0:
                outward = original

        # Take the pair with the strongest normal, so thin cells stay stable.
        best, best_score = None, 0.0
        owners = {}
        for f in cell:
            for edge in loop_edges(faces[f]):
                owners.setdefault(edge, []).append(f)
        for a, b in owners.values():
            normal = godot_normal(vertices, faces[a], faces[b])
            score = dot(normal, normal)
            if score > best_score:
                best, best_score = (a, b, normal), score
        if best is None:
            raise OffError(f"cell {number} is degenerate, cannot orient it")
        a, b, normal = best
        if dot(normal, outward) < 0:
            a, b = b, a
        cells[number] = [a, b] + [f for f in cell if f not in (a, b)]
    return pieces


def format_number(x):
    text = f"{x:.10f}".rstrip("0")
    if text.endswith("."):
        text += "0"
    return "0.0" if text == "-0.0" else text


def element_line(indices, colour):
    return " ".join(map(str, [len(indices), *indices, *(colour or ())]))


def write_off(path, vertices, faces, cells, face_colours, cell_colours):
    n_edges = len({e for f in faces for e in loop_edges(f)})
    lines = ["4OFF", "# Vertices, Faces, Edges, Cells",
             f"{len(vertices)} {len(faces)} {n_edges} {len(cells)}", "", "# Vertices"]
    lines += [" ".join(map(format_number, v)) for v in vertices]
    lines += ["", "# Faces"]
    lines += [element_line(f, c) for f, c in zip(faces, face_colours)]
    lines += ["", "# Cells"]
    lines += [element_line(f, c) for f, c in zip(cells, cell_colours)]
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(lines) + "\n")
    return n_edges


def convert(source, force_hull=False, keep_orientation=False,
            max_cells=DEFAULT_MAX_CELLS, standard=False, shape_kind=None):
    vertices, counts, body, rounding = read_off(source)
    holed = any(part in source.stem.lower() for part in HOLED_NAME_PARTS)
    reason = "--hull was given" if force_hull else None
    if shape_kind:
        result, note = forced_shape(shape_kind, vertices, rounding, max_cells)
        holed, reason, keep_orientation = True, None, False
    elif not force_hull:
        try:
            *structure, note = from_file_structure(vertices, counts, body)
            result = clean(vertices, *structure)
            if holed:
                outward_normals(*result[:3])  # make sure it can be oriented
        except (Unusable, OffError) as error:
            if isinstance(error, OffError) and not holed:
                raise
            reason = str(error)
    if reason and holed:
        result, note = rebuild_torus(
            source, vertices, counts, body, rounding, max_cells, standard, reason
        )
        keep_orientation = False
    elif reason:
        *structure, note = from_convex_hull(vertices, rounding, force_hull)
        note += f"\n      because {reason}"
        try:
            result = clean(vertices, *structure)
        except Unusable as error:
            raise OffError(
                f"the hull rebuild failed ({error}); try exporting with more decimal places"
            ) from None
        keep_orientation = False  # the hull has no original orientation

    too_many = None
    if max_cells and len(result[2]) > max_cells:
        before = len(result[2])
        reduced = reduce_cells(result, max_cells, holed, rounding)
        if reduced:
            result, how = reduced
            note += f"\n      reduced from {before} cells: {how}"
            keep_orientation = False
        if len(result[2]) > max_cells:
            too_many = f"      WARNING: could not get down to {max_cells} cells"

    vertices, faces, cells, face_colours, cell_colours = result
    pieces = orient(vertices, faces, cells, keep_orientation)
    target = source.with_name(source.stem + "_poly.off")
    n_edges = write_off(target, vertices, faces, cells, face_colours, cell_colours)
    print(f"OK    {source.name} -> {target.name}: {len(vertices)} vertices, "
          f"{len(faces)} faces, {n_edges} edges, {len(cells)} cells")
    print(f"      {note}")
    if too_many:
        print(too_many)
    if len(vertices) - n_edges + len(faces) - len(cells) != 0:
        print("      WARNING: V - E + F - C is not 0, so the surface may be pinched "
              "or broken. Check this shape in Godot")
    if pieces > 1:
        print(f"      WARNING: {pieces} separate surfaces, each pointed outward on its own "
              "(wrong for an inner cavity; see --keep-orientation)")
    if n_edges > 20000:
        print("      note: godot-4d may be slow to import a mesh this large")


def main():
    parser = argparse.ArgumentParser(description="Make *_poly.off copies for godot-4d PolyMesh4D.")
    parser.add_argument("paths", nargs="*", type=Path,
                        help="OFF or wireframe .tres files, or folders (default: .)")
    parser.add_argument("--hull", action="store_true",
                        help="ignore faces/cells and take the convex hull of the vertices")
    parser.add_argument("--keep-orientation", action="store_true",
                        help="keep the file's cell orientation instead of working out outward normals")
    parser.add_argument("--max-cells", type=int, default=DEFAULT_MAX_CELLS, metavar="N",
                        help=f"reduce meshes with more cells than this (default {DEFAULT_MAX_CELLS}, "
                             "0 = no limit)")
    parser.add_argument("--standard", action="store_true",
                        help="if a torus file can't be matched, write a standard torus of its size")
    parser.add_argument("--shape", choices=("torisphere", "spheritorus"),
                        help="build this torus for the named files, sized like the torus in each")
    parser.add_argument("--thickness", type=float, metavar="T",
                        help="size along W for .tres models (default: the model's smallest width)")
    args = parser.parse_args()
    if args.thickness is not None and not (0 < args.thickness < math.inf):
        parser.error("--thickness must be a positive number")
    if args.shape:
        if any(path.suffix.lower() == ".tres" for path in args.paths):
            parser.error("--shape is only for .off files")
        if args.hull:
            parser.error("--shape and --hull can't be used together")
        if not args.paths or any(path.is_dir() for path in args.paths):
            parser.error("--shape needs file names, for example: torisphere.off --shape torisphere")
    if args.max_cells < 0:
        parser.error("--max-cells can't be negative")

    sources, failed = [], 0
    for path in args.paths or [Path(".")]:
        if path.is_dir():
            for name in DEFAULT_NAMES:
                if (path / name).is_file():
                    sources.append(path / name)
                elif name not in OPTIONAL_NAMES:
                    print(f"SKIP  {path / name}: not found")
                    failed += 1
            sources += [path / name for name in EXTRA_NAMES if (path / name).is_file()]
            if not any((path / n).is_file() for n in OPTIONAL_NAMES):
                print(f"SKIP  {path / 'sphereinder.off'}: not found")
                failed += 1
        else:
            sources.append(path)

    for source in sources:
        if source.stem.endswith("_poly"):
            print(f"SKIP  {source.name}: already a _poly file")
            continue
        try:
            if source.suffix.lower() == ".tres":
                convert_tres(source, args.thickness, args.max_cells)
            else:
                convert(source, args.hull, args.keep_orientation, args.max_cells,
                        args.standard, args.shape)
        except (OffError, Unusable, OSError) as error:
            print(f"FAIL  {source}: {error}")
            failed += 1
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())