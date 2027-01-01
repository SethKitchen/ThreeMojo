# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Indexed control meshes and their editable face outlines.

One mesh owns a vertex list. The stroke and edit APIs see one entity
per face. The first entity carries the topology. Reconcile the points
by index, never by coordinate: coincident vertices can be distinct.
"""

from extensions.drafting.drawing import Entity
from extensions.drafting.ids import POLYLINE_ENTITY
from extensions.drafting.tags import (
    DxfTag,
    put_number,
    put_tag,
    tag_integer,
    tag_number,
)
from extensions.sdf.vector import V3
from std.math import isfinite


struct MeshTopology(Copyable, Movable):
    """The base vertices, indexed faces and edge data of one mesh."""

    var polyface: Bool
    """True for a polyface `POLYLINE`. False for `MESH`."""
    var vertices: List[V3]
    """The source coordinates, including vertices on no face."""
    var faces: List[List[Int]]
    """Zero-based vertex indices in face order. The face holds hidden edges."""
    var version: Int
    """Subdivision surface version, group 71."""
    var blend: Bool
    """Whether to blend creases, group 72."""
    var levels: Int
    """Number of subdivision levels, group 91."""
    var edges: List[Tuple[Int, Int]]
    """Zero-based endpoint pairs in the order of the crease list."""
    var creases: List[Float64]
    """One crease per listed edge, or an empty list."""

    def __init__(out self, vertices: List[V3], polyface: Bool = False):
        """Start a mesh without faces or edges.

        Args:
            vertices: The vertex table in source order.
            polyface: Whether the source uses signed face records.
        """
        self.vertices = vertices.copy()
        self.polyface = polyface
        self.faces = List[List[Int]]()
        self.version = 2
        self.blend = False
        self.levels = 0
        self.edges = List[Tuple[Int, Int]]()
        self.creases = List[Float64]()

    def read_edges(mut self, tags: List[DxfTag], start: Int, end: Int) raises:
        """Read the bounded edge and crease lists after the last face.

        Args:
            tags: The drawing tags.
            start: First tag after the face list.
            end: End of the mesh record.

        Raises:
            Error: If a number cannot be read.
        """
        # Group 90 is reused for property overrides. Do not consume
        # those values as vertex indices. Keep usable faces on a short tail.
        if start >= end or tags[start].code != 94:
            return
        var count = tag_integer(tags[start])
        var at = start + 1
        if count < 0 or count > (end - at) // 2:
            return
        var edges = List[Tuple[Int, Int]]()
        for _ in range(count):
            if tags[at].code != 90 or tags[at + 1].code != 90:
                return
            var a = tag_integer(tags[at])
            var b = tag_integer(tags[at + 1])
            if min(a, b) < 0 or max(a, b) >= len(self.vertices):
                return
            edges.append((a, b))
            at += 2
        self.edges = edges^
        if at >= end or tags[at].code != 95:
            return
        var size = tag_integer(tags[at])
        at += 1
        if size != count or size > end - at:
            return
        var creases = List[Float64]()
        for i in range(size):
            if tags[at + i].code != 140:
                return
            creases.append(tag_number(tags[at + i]))
        self.creases = creases^

    def write_surface(self, mut out: String, points: List[V3]):
        """Append subdivision data after the common entity tags.

        Args:
            out: The DXF text.
            points: The current vertex coordinates in source order.
        """
        put_tag(out, 100, "AcDbSubDMesh")
        put_tag(out, 71, String(self.version))
        put_tag(out, 72, "1" if self.blend else "0")
        put_tag(out, 91, String(self.levels))
        put_tag(out, 92, String(len(points)))
        for i in range(len(points)):  # pragma: no branch
            put_number(out, 10, points[i].x)
            put_number(out, 20, points[i].y)
            put_number(out, 30, points[i].z)
        var size = len(self.faces)
        for i in range(len(self.faces)):  # pragma: no branch
            size += len(self.faces[i])
        put_tag(out, 93, String(size))
        for i in range(len(self.faces)):  # pragma: no branch
            ref face = self.faces[i]
            put_tag(out, 90, String(len(face)))
            for j in range(len(face)):  # pragma: no branch
                put_tag(out, 90, String(face[j]))
        put_tag(out, 94, String(len(self.edges)))
        for i in range(len(self.edges)):
            put_tag(out, 90, String(self.edges[i][0]))
            put_tag(out, 90, String(self.edges[i][1]))
        put_tag(out, 95, String(len(self.creases)))
        for i in range(len(self.creases)):
            put_number(out, 140, self.creases[i])
        put_tag(out, 90, "0")


def mesh_vertices(entities: List[Entity], first: Int) -> Optional[List[V3]]:
    """Reconcile the current corner coordinates of a mesh.

    Args:
        entities: The entities of a space or block.
        first: Index of the first face.

    Returns:
        The current vertex table. Returns none for a split or incomplete mesh.
    """
    if first < 0 or first >= len(entities) or not entities[first].mesh:
        return None
    ref base = entities[first]
    ref mesh = base.mesh.value()
    var count = len(mesh.faces)
    if count == 0 or count > len(entities) - first:
        return None
    if len(mesh.creases) != 0 and len(mesh.creases) != len(mesh.edges):
        return None
    for i in range(len(mesh.edges)):
        var a = mesh.edges[i][0]
        var b = mesh.edges[i][1]
        if min(a, b) < 0 or max(a, b) >= len(mesh.vertices):
            return None
    var points = mesh.vertices.copy()
    var seen = List[Bool](length=len(points), fill=False)
    for i in range(count):  # pragma: no branch
        ref face = entities[first + i]
        ref indices = mesh.faces[i]
        if (
            face.mesh_face != i + 1
            or (i != 0 and Bool(face.mesh))
            or face.kind != POLYLINE_ENTITY
            or not face.closed
            or not face.filled
            or face.face != 3
            or face.attachment
            or face.modeler
            or len(indices) < 3
            or (mesh.polyface and len(indices) > 4)
            or len(face.points) != len(indices)
            or len(face.bulges) != len(indices)
            or face.layer != base.layer
            or face.color != base.color
            or face.rgb != base.rgb
            or face.color_name != base.color_name
            or face.line_type != base.line_type
            or face.line_scale != base.line_scale
            or face.line_weight != base.line_weight
            or face.transparency != base.transparency
            or face.thickness != 0.0
            or face.extrusion.x != 0.0
            or face.extrusion.y != 0.0
            or face.extrusion.z != 1.0
            or len(face.start_widths) != 0
            or len(face.end_widths) != 0
        ):
            return None
        if not mesh.polyface and face.hidden != 0:
            return None
        for j in range(len(indices)):  # pragma: no branch
            var n = indices[j]
            if n < 0 or n >= len(points) or face.bulges[j] != 0.0:
                return None
            var p = face.points[j]
            if seen[n] and (
                points[n].x != p.x or points[n].y != p.y or points[n].z != p.z
            ):
                return None
            points[n] = p
            seen[n] = True
    return points^


def set_mesh_vertex(
    mut entities: List[Entity], first: Int, vertex: Int, point: V3
) raises:
    """Change one control point and every face that uses it.

    Args:
        entities: The entities of one space or block.
        first: Index of the first face.
        vertex: Zero-based control point index.
        point: The new world coordinates.

    Raises:
        Error: If the mesh is incomplete, the index is invalid or the point is not finite.
    """
    var points = mesh_vertices(entities, first)
    if not points:
        raise Error("The faces do not form an indexed mesh")
    if vertex < 0 or vertex >= len(points.value()):
        raise Error("The mesh has no such vertex")
    if not isfinite(point.x) or not isfinite(point.y) or not isfinite(point.z):
        raise Error("A mesh point must be finite")
    points.value()[vertex] = point
    entities[first].mesh.value().vertices = points.take()
    var count = len(entities[first].mesh.value().faces)
    for i in range(count):  # pragma: no branch
        var size = len(entities[first + i].points)
        for j in range(size):  # pragma: no branch
            if entities[first].mesh.value().faces[i][j] == vertex:
                entities[first + i].points[j] = point
