# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A bounding volume hierarchy over triangles, for many rays against one
scene that does not move.

It takes the place of the `three-mesh-bvh` package, which three.js's
`RayTracedRadiosity` traces its rays through. The triangles are given in
world space. A box is split at the middle of its triangles' centers along
its longest axis, until it holds `LEAF_TRIANGLES` or less. A split that
separates nothing, and any split deeper than `MIDDLE_DEPTH`, halves the
list instead, so the tree is never deeper than the walk's stack.

`first_hit` returns the closest triangle a ray reaches, from either side.
`any_hit` returns whether anything stands in its way, and stops at the
first triangle it finds.
"""

from math.vector3 import Vector3


# The most triangles a leaf holds.
comptime LEAF_TRIANGLES = 4
# Below this depth a box halves its list in place of its space.
comptime MIDDLE_DEPTH = 32
# The walk's stack. Halving a list of any length that fits in memory adds
# less than 48 levels to `MIDDLE_DEPTH`.
comptime STACK = 96
# A reach that never ends.
comptime UNBOUNDED_RAY = Float32.max_finite


@fieldwise_init
struct BvhHit(ImplicitlyCopyable):
    """Where a ray reaches a triangle."""

    # The triangle, by its place in the list the hierarchy was built from.
    var triangle: Int
    # How far along the ray, in the units of its direction.
    var distance: Float32
    # The weights of the second and the third corner. The first corner's
    # is what is left of one.
    var u: Float32
    var v: Float32
    # Whether the ray meets the side the corners wind counter-clockwise on.
    var front: Bool


@fieldwise_init
struct _Node(ImplicitlyCopyable):
    """One box. A leaf has a `count` and starts at `first`; a branch has a
    `count` of zero, its left child is the next node, and `first` is its
    right child."""

    var low: Vector3
    var high: Vector3
    var first: Int
    var count: Int


struct TriangleBvh(Movable):
    """The hierarchy. See the module docstring."""

    var corners: List[Vector3]
    var _nodes: List[_Node]
    var _order: List[Int]

    def __init__(out self, var corners: List[Vector3]) raises:
        """Build the hierarchy.

        Args:
            corners: Three corners a triangle.

        Raises:
            Error: If the corners are not a multiple of three, or one is
                not finite.
        """
        if len(corners) % 3 != 0:
            raise Error("A triangle hierarchy takes three corners a triangle")
        for corner in corners:
            if not corner.is_finite():
                raise Error("A triangle hierarchy's corners must be finite")
        var count = len(corners) // 3
        var nodes = List[_Node]()
        var order = List[Int]()
        for index in range(count):
            order.append(index)
        if count > 0:
            _build(corners, nodes, order, 0, count, 0)
        self.corners = corners^
        self._nodes = nodes^
        self._order = order^

    def triangle_count(self) -> Int:
        """Return how many triangles the hierarchy holds.

        Returns:
            The count.
        """
        return len(self._order)

    def _walk(
        self,
        origin: Vector3,
        direction: Vector3,
        reach: Float32,
        any: Bool,
    ) -> Optional[BvhHit]:
        """Return the closest hit nearer than `reach`, or, with `any`, the
        first one found."""
        if len(self._nodes) == 0:
            return None
        var best = Optional[BvhHit](None)
        var limit = reach
        var inverse = Vector3(1 / direction.x, 1 / direction.y, 1 / direction.z)
        var stack = Array[Int, STACK](fill=0)
        var top = 1
        while top > 0:
            top -= 1
            var at = stack[top]
            ref node = self._nodes[at]
            if not _enters(node, origin, inverse, limit):
                continue
            if node.count == 0:
                stack[top] = node.first
                stack[top + 1] = at + 1
                top += 2
                continue
            # A leaf is never empty.
            for slot in range(  # pragma: no branch
                node.first, node.first + node.count
            ):
                var hit = self._meets(
                    self._order[slot], origin, direction, limit
                )
                if not Bool(hit):
                    continue
                if any:
                    return hit
                limit = hit.value().distance
                best = hit
        return best

    def _meets(
        self,
        triangle: Int,
        origin: Vector3,
        direction: Vector3,
        limit: Float32,
    ) -> Optional[BvhHit]:
        """Return where a ray meets one triangle nearer than `limit`:
        Moller and Trumbore's test, from both sides."""
        var a = self.corners[triangle * 3]
        var e1 = self.corners[triangle * 3 + 1] - a
        var e2 = self.corners[triangle * 3 + 2] - a
        var p = direction
        p.cross(e2)
        var determinant = e1.dot(p)
        if determinant == 0:
            return None
        var from_a = origin - a
        var u = from_a.dot(p) / determinant
        if not (u >= 0 and u <= 1):
            return None
        var q = from_a
        q.cross(e1)
        var v = direction.dot(q) / determinant
        if not (v >= 0 and u + v <= 1):
            return None
        var distance = e2.dot(q) / determinant
        if not (distance > 0 and distance < limit):
            return None
        return BvhHit(triangle, distance, u, v, determinant > 0)

    def first_hit(
        self,
        origin: Vector3,
        direction: Vector3,
        reach: Float32 = UNBOUNDED_RAY,
    ) -> Optional[BvhHit]:
        """Return the closest triangle a ray reaches.

        Args:
            origin: Where the ray starts.
            direction: Which way it goes. It need not be a unit.
            reach: How far it goes, in lengths of `direction`.

        Returns:
            The hit, or none.
        """
        return self._walk(origin, direction, reach, False)

    def any_hit(
        self,
        origin: Vector3,
        direction: Vector3,
        reach: Float32 = UNBOUNDED_RAY,
    ) -> Bool:
        """Return whether a triangle stands in a ray's way.

        Args:
            origin: Where the ray starts.
            direction: Which way it goes. It need not be a unit.
            reach: How far it goes, in lengths of `direction`.

        Returns:
            True if one does.
        """
        return Bool(self._walk(origin, direction, reach, True))


def _axis(point: Vector3, axis: Int) -> Float32:
    """Return one component of a point."""
    if axis == 0:
        return point.x
    return point.y if axis == 1 else point.z


def _enters(
    node: _Node, origin: Vector3, inverse: Vector3, limit: Float32
) -> Bool:
    """Return whether a ray crosses a box nearer than `limit`. A product
    that is not a number, from a ray along a face, leaves the interval as
    it is."""
    var near = Float32(0)
    var far = limit
    # Three axes.
    for axis in range(3):  # pragma: no branch
        var start = _axis(origin, axis)
        var over = _axis(inverse, axis)
        var one = (_axis(node.low, axis) - start) * over
        var two = (_axis(node.high, axis) - start) * over
        if two < one:
            var kept = one
            one = two
            two = kept
        # The far side is widened by a few rounding errors, so that a ray
        # does not slip between two boxes that touch.
        two *= 1.0000005
        if one > near:
            near = one
        if two < far:
            far = two
    return near <= far


def _center(corners: List[Vector3], triangle: Int, axis: Int) -> Float32:
    """Return a third of the sum of a triangle's corners on one axis."""
    return (
        _axis(corners[triangle * 3], axis) / 3
        + _axis(corners[triangle * 3 + 1], axis) / 3
        + _axis(corners[triangle * 3 + 2], axis) / 3
    )


def _build(
    corners: List[Vector3],
    mut nodes: List[_Node],
    mut order: List[Int],
    start: Int,
    end: Int,
    depth: Int,
):
    """Add the node over `order[start:end]`, and every node under it."""
    var low = corners[order[start] * 3]
    var high = low
    var first = Vector3(
        _center(corners, order[start], 0),
        _center(corners, order[start], 1),
        _center(corners, order[start], 2),
    )
    var near = first
    var far = first
    # The range is never empty, and a triangle has three corners.
    for slot in range(start, end):  # pragma: no branch
        var triangle = order[slot]
        for corner in range(3):  # pragma: no branch
            low.min(corners[triangle * 3 + corner])
            high.max(corners[triangle * 3 + corner])
        var center = Vector3(
            _center(corners, triangle, 0),
            _center(corners, triangle, 1),
            _center(corners, triangle, 2),
        )
        near.min(center)
        far.max(center)
    var at = len(nodes)
    nodes.append(_Node(low, high, start, end - start))
    if end - start <= LEAF_TRIANGLES:
        return
    var size = far - near
    var axis = 0
    if size.y > size.x:
        axis = 1
    if size.z > _axis(size, axis):
        axis = 2
    var middle = start
    if depth < MIDDLE_DEPTH:
        var plane = _axis(near, axis) / 2 + _axis(far, axis) / 2
        for slot in range(start, end):  # pragma: no branch
            if _center(corners, order[slot], axis) < plane:
                order.swap_elements(slot, middle)
                middle += 1
    if middle == start or middle == end:
        middle = start + (end - start) // 2
    nodes[at].count = 0
    _build(corners, nodes, order, start, middle, depth + 1)
    nodes[at].first = len(nodes)
    _build(corners, nodes, order, middle, end, depth + 1)
