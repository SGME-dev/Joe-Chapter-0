#!/usr/bin/env python3
"""Copy every godot-4d ArrayWireMesh4D .tres as an ArrayPolyMesh4D .tres.

    python wire_to_poly.py                      # this folder and its subfolders
    python wire_to_poly.py meshes human.tres    # chosen folders or files
    python wire_to_poly.py --thickness 29       # size along W for 3D models
    python wire_to_poly.py --overwrite          # replace earlier copies

Each name.tres gets a copy called name_poly.tres next to it. The originals are
never changed. Other kinds of .tres are ignored, and so are the "addons" and
hidden folders (unless you name them).

A wire mesh only stores edges, so the surfaces have to be worked out:
  * 3D model (flat in W): every triangle of edges becomes a face. Cut ends and
    other holes are covered, the inside is filled, and the solid is extruded
    along W. All files get the same thickness, so split parts match: the
    smallest width of the biggest model found.
  * If a piece can't be closed and filled, only its surface is extruded. It
    shows up in Godot, but is hollow when turned into the 4th dimension.
  * 4D wireframe: converted if it is the outline of a convex shape.

Materials aren't copied (wire materials don't suit PolyMesh).
Needs convert_off.py in the same folder, plus numpy and scipy.
"""

import argparse
import itertools
import math
import re
import sys
from collections import Counter
from pathlib import Path

try:
    import numpy as np
    from scipy.optimize import linprog
except ImportError:
    sys.exit("This script needs numpy and scipy: pip install numpy scipy")
try:
    import convert_off as base
    from convert_off import OffError

    base.fill_solid  # an older copy doesn't have it
except (ImportError, AttributeError):
    sys.exit("Put the latest convert_off.py in the same folder as this script.")


def resource_type(path):
    try:
        with open(path, encoding="utf-8-sig", errors="replace") as file:
            found = re.search(r'\[gd_resource[^\]]*?type="([^"]+)"', file.read(2000))
    except OSError:
        return None
    return found[1] if found else None


def find_files(paths):
    files = []
    for path in paths:
        if path.is_dir():
            for file in sorted(path.rglob("*.tres")):
                folders = file.relative_to(path).parts[:-1]
                if not any(f == "addons" or f.startswith(".") for f in folders):
                    files.append(file)
        else:
            files.append(path)
    return list(dict.fromkeys(files))


def is_flat(vertices):
    w = [v[3] for v in vertices]
    return max(w) - min(w) <= base.EPS * base.shape_size(vertices)


# --------------------------------------------------------------------------
# 3D models: triangles -> closed pieces -> filled -> extruded along W
# --------------------------------------------------------------------------
def find_pieces(edges):
    """Triangles of the wireframe, grouped into connected, consistently wound pieces."""
    near = {}
    for a, b in edges:
        if a != b:
            near.setdefault(a, set()).add(b)
            near.setdefault(b, set()).add(a)
    triangles = sorted({tuple(sorted((a, b, c)))
                        for a in near for b in near[a] for c in near[a] & near[b]})
    if not triangles:
        raise OffError("the wireframe has no triangles, so there are no faces to recover")
    owners = {}
    for i, triangle in enumerate(triangles):
        for edge in base.loop_edges(triangle):
            owners.setdefault(edge, []).append(i)
    if any(len(o) > 2 for o in owners.values()):
        raise OffError("some edges border more than two triangles, so the faces are ambiguous")
    unused = sum((min(a, b), max(a, b)) not in owners for a in near for b in near[a] if a < b)
    links = {i: [] for i in range(len(triangles))}
    for edge, shared in owners.items():
        if len(shared) == 2:  # neighbours must run along their edge in opposite directions
            ways = [1 if edge in ((a, b), (b, c)) or edge == (c, a) else -1
                    for a, b, c in (triangles[i] for i in shared)]
            i, j = shared
            links[i].append((j, -ways[0] * ways[1]))
            links[j].append((i, -ways[0] * ways[1]))
    signs, groups = base.propagate(links)
    pieces = []
    for group in groups:
        wound = [triangles[i] if signs[i] > 0 else
                 (triangles[i][0], triangles[i][2], triangles[i][1]) for i in group]
        pieces.append(wound)
    return pieces, unused


def volume(points, triangles):
    corners = points[np.array(triangles)] - points.mean(axis=0)
    return float(np.linalg.det(corners).sum()) / 6


def cap_holes(points, triangles):
    """Close every hole with a fan around its middle. Returns (points, triangles, holes)."""
    directed = {(u, v) for a, b, c in triangles for u, v in ((a, b), (b, c), (c, a))}
    open_edges = {}  # the way a cap triangle has to run along each hole edge
    for u, v in sorted(directed):
        if (v, u) not in directed:
            open_edges.setdefault(v, []).append(u)
    loops = []
    while open_edges:
        path = [next(iter(open_edges))]
        while path:
            here = path[-1]
            if here not in open_edges:
                break
            following = open_edges[here].pop()
            if not open_edges[here]:
                del open_edges[here]
            if following in path:  # a simple loop is complete
                start = path.index(following)
                loops.append(path[start:])
                path = path[: start + 1] if start else ([following] if following in open_edges else [])
            else:
                path.append(following)
    points = [list(p) for p in points]
    triangles = list(triangles)
    for loop in loops:
        if len(loop) == 3:
            triangles.append(tuple(loop))
            continue
        middle = len(points)
        points.append([sum(points[i][k] for i in loop) / len(loop) for k in range(3)])
        triangles += [(a, b, middle) for a, b in zip(loop, loop[1:] + loop[:1])]
    return np.array(points), triangles, len(loops)


def fill_piece(points, triangles):
    """Close and fill one piece, or raise OffError."""
    points, triangles, holes = cap_holes(points, triangles)
    uses = Counter(e for t in triangles for e in base.loop_edges(t))
    if len({frozenset(t) for t in triangles}) != len(triangles) or set(uses.values()) != {2}:
        raise OffError("its holes can't be covered")
    size = float(np.ptp(points, axis=0).max())
    if abs(volume(points, triangles)) < 1e-6 * size**3:
        raise OffError("it encloses no volume")
    wound = base.outward_triangles(np, points, triangles)
    for seed, attempt in itertools.product(range(3), range(2)):
        if attempt == 0:
            try:
                repaired, moved = base.separate_surface(np, points, wound, seed)
            except OffError:
                raise OffError("once closed, the surface crosses itself too deeply") from None
            closed = base.outward_triangles(np, repaired, wound)
        filled = base.fill_solid(np, linprog, repaired, closed, base.Jitter(attempt))
        if filled:
            inner, tets = filled
            corners = np.array(inner)[np.array(tets)]
            got = float(np.abs(np.linalg.det(corners[:, 1:] - corners[:, :1])).sum()) / 6
            wanted = abs(volume(repaired, closed))
            if abs(got - wanted) <= 1e-6 * wanted:
                return inner, closed, tets, holes, len(moved)
    raise OffError("its inside couldn't be filled")


class Mesh:
    """Faces are vertex loops; every cell remembers which way it should face."""

    def __init__(self):
        self.vertices, self.faces, self.cells, self.outward = [], [], [], []

    def add(self, vertices, faces, cells, outward):
        v, f = len(self.vertices), len(self.faces)
        self.vertices += vertices
        self.faces += [[v + i for i in face] for face in faces]
        self.cells += [[f + i for i in cell] for cell in cells]
        self.outward += outward


def add_extrusion(mesh, points, triangles, tets, w, thickness):
    """Add (surface x W interval), plus the two filled ends if there are tetrahedra."""
    points = [[float(x) for x in p] for p in points]
    vertices, faces, cells = base.extrude(points, triangles, tets, w, thickness)
    outward = [[0.0, 0.0, 0.0, side] for side in (-1.0, 1.0) for _ in tets]
    for a, b, c in triangles:
        n = np.cross(np.subtract(points[b], points[a]), np.subtract(points[c], points[a]))
        outward.append([*map(float, n), 0.0])
    used = sorted({i for face in faces for i in face})
    index = {old: new for new, old in enumerate(used)}
    mesh.add([vertices[i] for i in used],
             [[index[i] for i in face] for face in faces], cells, outward)


def convert_model(mesh, vertices, edges, thickness):
    pieces, unused = find_pieces(edges)
    w = sum(v[3] for v in vertices) / len(vertices)
    notes = []
    if unused:
        notes.append(f"left out {unused} edge(s) that aren't part of any triangle")
    for number, piece in enumerate(pieces, 1):
        used = sorted({i for t in piece for i in t}, key=lambda i: (vertices[i], i))
        index = {old: new for new, old in enumerate(used)}
        points = np.array([vertices[i][:3] for i in used], dtype=float)
        triangles = [tuple(index[i] for i in t) for t in piece]
        label = f"piece {number}: " if len(pieces) > 1 else ""
        try:
            inner, closed, tets, holes, moved = fill_piece(points, triangles)
        except OffError as error:
            if volume(points, triangles) < 0:
                triangles = [(a, c, b) for a, b, c in triangles]
            size = float(np.ptp(points, axis=0).max())
            solid = [t for t in triangles if np.linalg.norm(np.cross(
                points[t[1]] - points[t[0]], points[t[2]] - points[t[0]])) > 1e-10 * size**2]
            if not solid:
                notes.append(f"{label}left out, its triangles are flat")
                continue
            add_extrusion(mesh, points, solid, [], w, thickness)
            notes.append(f"{label}HOLLOW (surface only) because {error}")
            continue
        add_extrusion(mesh, inner, closed, tets, w, thickness)
        if holes:
            notes.append(f"{label}covered {holes} hole(s)")
        if moved:
            notes.append(f"{label}moved {moved} points slightly where the surface "
                         "crossed or touched itself")
    return notes


# --------------------------------------------------------------------------
# 4D wireframes
# --------------------------------------------------------------------------
def convert_4d(mesh, vertices, edges):
    faces, cells, _, _, note = base.from_convex_hull(vertices)
    hull_edges = {e for face in faces for e in base.loop_edges(face)}
    wire_edges = {(min(a, b), max(a, b)) for a, b in edges if a != b}
    used = {i for face in faces for i in face}
    if len(used) != len(vertices) or not wire_edges <= hull_edges:
        raise OffError("this 4D wireframe isn't the outline of a convex shape, so its cells "
                       "can't be worked out from the edges")
    middle = base.centroid(vertices)
    outward = [base.sub(base.centroid([vertices[i] for i in {i for f in c for i in faces[f]}]),
                        middle) for c in cells]
    mesh.add(vertices, faces, cells, outward)
    extra = len(hull_edges - wire_edges)
    return ["built as a convex 4D shape"
            + (f" ({extra} edges were added to complete it)" if extra else "")]


# --------------------------------------------------------------------------
# PolyMesh data and writing
# --------------------------------------------------------------------------
def to_poly_data(mesh):
    """(edges, faces as edge lists, cells as face lists), each cell facing outward.

    godot-4d reads a cell's direction from its first two faces (which must share
    an edge), so the best such pair is put first, in the right order."""
    edge_ids, edges, faces = {}, [], []
    for loop in mesh.faces:
        face = []
        for a, b in zip(loop, loop[1:] + loop[:1]):
            key = (min(a, b), max(a, b))
            if key not in edge_ids:
                edge_ids[key] = len(edges)
                edges.append(key)
            face.append(edge_ids[key])
        faces.append(face)

    def normal(first, second):
        """Same four vertices, in the same order, as PolyMesh4D uses."""
        common = next(e for e in first if e in second)
        start, end = edges[common]
        far = []
        for face in (first, second):
            a, b = edges[face[(face.index(common) + 1) % len(face)]]
            far.append(b if a in (start, end) else a)
        origin = mesh.vertices[far[0]]
        spans = [base.sub(mesh.vertices[i], origin) for i in (start, end, far[1])]
        lengths = [math.sqrt(base.dot(s, s)) or 1.0 for s in spans]
        return base.perpendicular(*([x / n for x in s] for s, n in zip(spans, lengths)))

    cells = []
    for cell, outward in zip(mesh.cells, mesh.outward):
        owners = {}
        for f in cell:
            for e in faces[f]:
                owners.setdefault(e, []).append(f)
        pairs = [o[:2] for o in owners.values() if len(o) >= 2]
        if not pairs:
            raise OffError("a cell has no two faces that share an edge")
        scored = [(a, b, normal(faces[a], faces[b])) for a, b in pairs]
        a, b, n = max(scored, key=lambda item: base.dot(item[2], item[2]))
        if base.dot(n, n) < 1e-14:
            raise OffError("a cell came out completely flat")
        if base.dot(n, outward) < 0:
            a, b = b, a
        cells.append([a, b] + [f for f in cell if f not in (a, b)])
    return edges, faces, cells


def write_tres(path, name_line, vertices, edges, faces, cells):
    def ints(values):
        return f"PackedInt32Array({', '.join(map(str, values))})"

    numbers = ", ".join(base.format_number(x) for v in vertices for x in v)
    lines = ['[gd_resource type="ArrayPolyMesh4D" format=4]', "", "[resource]"]
    if name_line:
        lines.append(name_line)
    lines += [
        f"poly_cell_vertices = PackedVector4Array({numbers})",
        f"edge_indices = {ints(i for edge in edges for i in edge)}",
        f"poly_cell_indices = Array[Array]([[{', '.join(map(ints, faces))}], "
        f"[{', '.join(map(ints, cells))}]])",
    ]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


def convert_file(source, target, thickness):
    vertices, edges = base.read_tres_wire(source)
    if len(vertices) < 3:
        raise OffError("the mesh has too few vertices")
    mesh = Mesh()
    if is_flat(vertices):
        if thickness is None:
            raise OffError("no thickness could be chosen; set one with --thickness")
        notes = convert_model(mesh, vertices, edges, thickness)
    else:
        notes = convert_4d(mesh, vertices, edges)
    if not mesh.cells:
        raise OffError("nothing solid could be made from this wireframe")
    edges, faces, cells = to_poly_data(mesh)
    text = source.read_text(encoding="utf-8-sig", errors="replace")
    name = re.search(r"^resource_name = .*$", text, re.MULTILINE)
    write_tres(target, name[0].rstrip() if name else None, mesh.vertices, edges, faces, cells)
    if re.search(r"^material = ", text, re.MULTILINE):
        notes.append("the material wasn't copied")
    print(f"OK    {source} -> {target.name}: {len(cells)} cells")
    for note in notes:
        print(f"      {note}")


def default_thickness(sources):
    """Smallest width of the biggest 3D model: one value, so split parts match."""
    best = None
    for source in sources:
        try:
            vertices, _ = base.read_tres_wire(source)
        except (OffError, OSError):
            continue
        if len(vertices) < 3 or not is_flat(vertices):
            continue
        widths = np.ptp(np.array(vertices)[:, :3], axis=0)
        size = float(np.linalg.norm(widths))
        if widths.min() > base.EPS * size and (best is None or size > best[0]):
            best = (size, float(widths.min()), source)
    return best


def main():
    parser = argparse.ArgumentParser(
        description="Copy ArrayWireMesh4D .tres files as ArrayPolyMesh4D .tres files.")
    parser.add_argument("paths", nargs="*", type=Path, help=".tres files or folders (default: .)")
    parser.add_argument("--thickness", type=float, metavar="T",
                        help="size along W for 3D models")
    parser.add_argument("--overwrite", action="store_true",
                        help="replace name_poly.tres files that already exist")
    args = parser.parse_args()
    if args.thickness is not None and not (0 < args.thickness < math.inf):
        parser.error("--thickness must be a positive number")

    failed, sources = 0, []
    for path in find_files(args.paths or [Path(".")]):
        if not path.is_file():
            print(f"FAIL  {path}: not found")
            failed += 1
        elif resource_type(path) == "ArrayWireMesh4D":
            sources.append(path)
    if not sources:
        print("No ArrayWireMesh4D .tres files found.")
        return 1

    thickness = args.thickness
    if thickness is None:
        # Look at every candidate, including ones already converted, so it stays the same.
        best = default_thickness(sources)
        if best:
            thickness = best[1]
            print(f"Thickness along W: {thickness:.4g} (from {best[2]})")

    done = skipped = 0
    for source in sources:
        target = source.with_name(source.stem + "_poly.tres")
        if target.exists() and not args.overwrite:
            print(f"SKIP  {source}: {target.name} already exists (--overwrite replaces it)")
            skipped += 1
            continue
        if target.exists() and resource_type(target) != "ArrayPolyMesh4D":
            print(f"SKIP  {source}: {target.name} isn't a PolyMesh, so it was left alone")
            skipped += 1
            continue
        try:
            print(f"      {source}: working...", flush=True)
            convert_file(source, target, thickness)
            done += 1
        except (OffError, OSError) as error:
            print(f"FAIL  {source}: {error}")
            failed += 1
        except Exception as error:  # keep going with the other files
            print(f"FAIL  {source}: unexpected {type(error).__name__}: {error}")
            failed += 1
    print(f"Done: {done} converted, {skipped} skipped, {failed} failed.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())