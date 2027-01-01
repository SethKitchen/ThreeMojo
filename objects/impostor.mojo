# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A card that shows the baked views of an object: three.js r188's
`Impostor`.

An impostor is a mesh of two triangles. It turns about the y axis of its
node toward the camera, and tilts with the elevation of the view. It costs
the same for any object, so it is the last level of an LOD, or one tree of
a far forest.

**Turning.** three.js turns the card in the vertex shader. Here
`Impostor.face` turns it. Call it for each camera before a frame, as
`Scene.update_lods` is called. The renderers then draw a plain mesh.

**Shadows.** In three.js the same card faces the light in the light's
shadow pass. Here `Impostor.cast` keeps a second card, which faces one
light, casts its shadow and draws nothing.

Many impostors can draw one `ImpostorAtlas`.
"""

from cameras.camera import Camera
from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import NORMAL, POSITION, UV, BufferGeometry
from core.geometry_store import GeometryId
from core.object3d import NodeId
from core.scene import Scene
from materials.impostor_nodes import (
    IMPOSTOR_SCALE,
    IMPOSTOR_TILE,
    IMPOSTOR_TURN,
)
from math.matrix4 import Matrix4
from math.quaternion import Quaternion
from math.vector3 import Vector3
from objects.impostor_atlas import ImpostorAtlas
from objects.impostor_layout import ImpostorCard
from objects.mesh import Mesh


@fieldwise_init
struct ImpostorView(ImplicitlyCopyable):
    """Where an impostor is seen from, in the world."""

    # The eye of a view with perspective, or a vector toward the eye of a
    # view without it.
    var toward: Vector3
    var perspective: Bool


def view_of[C: Camera](camera: C, scene: Scene) raises -> ImpostorView:
    """Return where a camera sees impostors from.

    Parameters:
        C: The camera's type.

    Args:
        camera: The camera.
        scene: The scene whose node the camera can ride, updated.

    Returns:
        The camera's eye for a camera with perspective, and the direction
        toward it for one without.

    Raises:
        Error: If the camera has no view or no projection.
    """
    var world = camera.view_matrix_in(scene)
    world.invert()
    # The last entry of a perspective matrix is zero.
    if camera.projection_matrix().elements[15] < 0.5:
        return ImpostorView(world.transform_point(Vector3(0, 0, 0)), True)
    return ImpostorView(world.transform_direction(Vector3(0, 0, 1)), False)


struct Impostor(Copyable, Movable):
    """A mesh that shows an `ImpostorAtlas` at a node."""

    # The node it hangs from, three.js's `Impostor` itself.
    var node: NodeId
    # The card the camera sees, and the one a light sees, if any.
    var card: GeometryId
    var shadow_card: Optional[GeometryId]

    def __init__(
        out self,
        mut scene: Scene,
        mut assets: Assets,
        atlas: ImpostorAtlas,
        node: NodeId,
        *,
        receive_shadow: Bool = False,
    ) raises:
        """Hang a card on a node, three.js's `new Impostor(atlas)`. It
        faces the +z axis of the node until `face` turns it.

        Args:
            scene: The scene. The card's mesh is added.
            assets: The assets of the atlas. The card is added.
            atlas: The views it shows.
            node: The node. Its transform places the object's origin.
            receive_shadow: Whether shadows fall on the card.

        Raises:
            Error: If the node is not in the scene.
        """
        self.node = node
        self.shadow_card = None
        self.card = assets.geometries.add(
            _geometry(atlas.layout.card(Vector3(0, 0, 1), False), Matrix4())
        )
        scene.add_mesh(
            Mesh(self.card, atlas.material, node, receive_shadow=receive_shadow)
        )

    def face(
        self,
        scene: Scene,
        mut assets: Assets,
        atlas: ImpostorAtlas,
        view: ImpostorView,
    ) raises:
        """Turn the card toward a camera, three.js's position node.

        Args:
            scene: The scene, updated.
            assets: The assets of the card.
            atlas: The views the card shows.
            view: Where the camera is; see `view_of`.

        Raises:
            Error: If the node's transform has no inverse, or the camera is
                at the center of the object.
        """
        self._turn(scene, assets, atlas, view, self.card)

    def cast(
        mut self,
        mut scene: Scene,
        mut assets: Assets,
        atlas: ImpostorAtlas,
        view: ImpostorView,
    ) raises:
        """Turn a card toward a light, so the light sees the object from
        its own side. The first call adds the card. It casts a shadow and
        draws nothing.

        Args:
            scene: The scene, updated.
            assets: The assets of the atlas.
            atlas: The views the card shows.
            view: Where the light is: for a directional light, the vector
                toward it and no perspective, and for a spot light its
                position and perspective.

        Raises:
            Error: As `face` raises.
        """
        if not self.shadow_card:
            var card = assets.geometries.add(
                _geometry(
                    atlas.layout.card(Vector3(0, 0, 1), False),
                    Matrix4(),
                )
            )
            self.shadow_card = card
            scene.add_mesh(
                Mesh(card, atlas.shadow_material, self.node, cast_shadow=True)
            )
        self._turn(scene, assets, atlas, view, self.shadow_card.value())

    def _turn(
        self,
        scene: Scene,
        mut assets: Assets,
        atlas: ImpostorAtlas,
        view: ImpostorView,
        card: GeometryId,
    ) raises:
        """Put the card that a view sees in the place of a card.

        Raises:
            Error: As `face` raises.
        """
        var world = scene.world_matrix(self.node)
        var inverse = world
        inverse.invert()
        var toward: Vector3
        if view.perspective:
            toward = inverse.transform_point(view.toward) - atlas.layout.center
        else:
            # The whole vector, not its direction: only its line matters.
            toward = inverse.transform_point(
                view.toward
            ) - inverse.transform_point(Vector3(0, 0, 0))
        assets.geometries.replace(
            card,
            _geometry(atlas.layout.card(toward, view.perspective), world),
        )


def _geometry(card: ImpostorCard, world: Matrix4) raises -> BufferGeometry:
    """Return the two triangles of a card on a node.

    Raises:
        Error: If the node's transform has no extent along an axis.
    """
    var place = Vector3(0, 0, 0)
    var turn = Quaternion.identity()
    var scale = Vector3(1, 1, 1)
    world.decompose(place, turn, scale)
    # A turn and its negative are the same, so w need not be kept.
    var sign = Float32(-1) if turn.w < 0 else Float32(1)
    var positions = List[Float32]()
    var normals = List[Float32]()
    var uvs = List[Float32]()
    var tiles = List[Float32]()
    var turns = List[Float32]()
    var scales = List[Float32]()
    for corner in [0, 1, 2, 0, 2, 3]:  # pragma: no branch
        var point = card.corners[corner]
        positions.extend([point.x, point.y, point.z])
        normals.extend([card.forward.x, card.forward.y, card.forward.z])
        uvs.append(Float32(1) if corner == 1 or corner == 2 else Float32(0))
        uvs.append(card.top if corner >= 2 else card.bottom)
        tiles.extend([card.view, card.blend, card.row])
        turns.extend([turn.x * sign, turn.y * sign, turn.z * sign])
        scales.extend([scale.y / scale.x, scale.y / scale.z])
    var out = BufferGeometry()
    out.set_attribute(String(POSITION), BufferAttribute(positions^, 3))
    out.set_attribute(String(NORMAL), BufferAttribute(normals^, 3))
    out.set_attribute(String(UV), BufferAttribute(uvs^, 2))
    out.set_attribute(String(IMPOSTOR_TILE), BufferAttribute(tiles^, 3))
    out.set_attribute(String(IMPOSTOR_TURN), BufferAttribute(turns^, 3))
    out.set_attribute(String(IMPOSTOR_SCALE), BufferAttribute(scales^, 2))
    return out^
